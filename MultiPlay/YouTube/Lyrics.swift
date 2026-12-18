import Foundation

/// Una línea de la letra y el segundo en que se canta.
struct LyricLine: Equatable, Identifiable {
    let id: Int
    let time: Double
    let text: String
}

/// La letra de una canción: sincronizada (cada línea con su tiempo, para el karaoke) o solo texto.
struct Lyrics: Equatable {
    let lines: [LyricLine]
    let synced: Bool

    var isEmpty: Bool { lines.isEmpty }

    /// La línea que se canta en el segundo `t` (nil antes de la primera).
    func index(at t: Double) -> Int? {
        guard synced, let first = lines.first, t >= first.time else { return nil }
        var lo = 0, hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lines[mid].time <= t { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// Cuándo acaba la línea `i` (empieza la siguiente).
    func end(of i: Int, duration: Double) -> Double {
        lines.indices.contains(i + 1) ? lines[i + 1].time : max(duration, (lines.last?.time ?? 0) + 4)
    }
}

/// Busca letras en LRCLIB (base de datos abierta de letras sincronizadas, sin cuenta ni clave).
/// Solo se envían el título, el artista y la duración de la canción.
enum LyricsService {
    static let endpoint = URL(string: "https://lrclib.net/api/search")!
    private static let cache = LyricsCache()

    struct Record: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    /// La letra de una canción (nil si no la hay). Prefiere la sincronizada y la de duración parecida.
    static func lyrics(title: String, artist: String, duration: Double) async throws -> Lyrics? {
        let key = "\(title)|\(artist)"
        if let hit = await cache.get(key) { return hit.value }
        var result: Lyrics?
        for query in queries(title: title, artist: artist) {
            let records = try await search(query)
            if let best = pick(records, duration: duration) { result = best; break }
        }
        await cache.set(key, result)
        return result
    }

    /// Qué preguntar, de lo más preciso a lo más amplio.
    static func queries(title: String, artist: String) -> [[String: String]] {
        let track = cleanTitle(title)
        let singer = primaryArtist(artist)
        var out: [[String: String]] = []
        if !track.isEmpty, !singer.isEmpty { out.append(["track_name": track, "artist_name": singer]) }
        // Vídeos con el título «Artista - Canción».
        let parts = title.components(separatedBy: " - ")
        if parts.count >= 2 {
            let left = primaryArtist(parts[0]), right = cleanTitle(parts.dropFirst().joined(separator: " - "))
            if !left.isEmpty, !right.isEmpty { out.append(["track_name": right, "artist_name": left]) }
        }
        let free = [track, singer].filter { !$0.isEmpty }.joined(separator: " ")
        if !free.isEmpty { out.append(["q": free]) }
        return out
    }

    private static func search(_ query: [String: String]) async throws -> [Record] {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!, timeoutInterval: 10)
        request.setValue("Prisma (reproductor de música para iOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return (try? JSONDecoder().decode([Record].self, from: data)) ?? []
    }

    /// La mejor: sincronizada antes que solo texto, y con la duración más parecida.
    static func pick(_ records: [Record], duration: Double) -> Lyrics? {
        func gap(_ r: Record) -> Double {
            guard duration > 0, let d = r.duration, d > 0 else { return 30 }
            return abs(d - duration)
        }
        let usable = records.filter { $0.instrumental != true }
        let synced = usable.filter { !($0.syncedLyrics ?? "").isEmpty }.sorted { gap($0) < gap($1) }
        if let best = synced.first {
            let lines = parseLRC(best.syncedLyrics ?? "")
            if !lines.isEmpty { return Lyrics(lines: lines, synced: true) }
        }
        let plain = usable.filter { !($0.plainLyrics ?? "").isEmpty }.sorted { gap($0) < gap($1) }
        if let best = plain.first {
            let lines = (best.plainLyrics ?? "").components(separatedBy: .newlines)
                .enumerated().map { LyricLine(id: $0.offset, time: 0, text: $0.element.trimmingCharacters(in: .whitespaces)) }
            return Lyrics(lines: lines, synced: false)
        }
        return nil
    }

    private static let timeTag = try! NSRegularExpression(pattern: "\\[(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?\\]")

    /// Lee el formato LRC: «[01:02.50] texto». Una línea puede tener varios tiempos (estribillos).
    static func parseLRC(_ text: String) -> [LyricLine] {
        var timed: [(Double, String)] = []
        for raw in text.components(separatedBy: .newlines) {
            let ns = raw as NSString
            let matches = timeTag.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            let lyric = ns.substring(from: matches.last!.range.upperBound).trimmingCharacters(in: .whitespaces)
            for m in matches {
                let minutes = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let seconds = Double(ns.substring(with: m.range(at: 2))) ?? 0
                var fraction = 0.0
                if m.range(at: 3).location != NSNotFound {
                    fraction = Double("0." + ns.substring(with: m.range(at: 3))) ?? 0
                }
                timed.append((minutes * 60 + seconds + fraction, lyric))
            }
        }
        return timed.sorted { $0.0 < $1.0 }.enumerated().map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }

    private static let noise = try! NSRegularExpression(
        pattern: "\\s*[\\(\\[][^\\)\\]]*\\b(official|oficial|video|vídeo|videoclip|audio|lyrics?|letra|visuali[sz]er|remaster(ed)?|feat|ft|prod|en vivo|live|hd|4k|mv|clip)\\b[^\\)\\]]*[\\)\\]]",
        options: .caseInsensitive)

    /// «Despacito (Official Video) ft. Justin Bieber» → «Despacito».
    static func cleanTitle(_ title: String) -> String {
        let ns = title as NSString
        var t = noise.stringByReplacingMatches(in: title, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        if let r = t.range(of: "\\s+(feat\\.?|ft\\.?|featuring)\\s+.*$", options: [.regularExpression, .caseInsensitive]) {
            t.removeSubrange(r)
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// «Luis Fonsi & Daddy Yankee» → «Luis Fonsi»; «LuisFonsiVEVO» → «LuisFonsi».
    static func primaryArtist(_ artist: String) -> String {
        var a = artist
        for marker in [" & ", ", ", " x ", " X ", " feat", " ft.", " Feat", " Ft."] {
            if let r = a.range(of: marker) { a = String(a[..<r.lowerBound]) }
        }
        a = a.replacingOccurrences(of: " - Topic", with: "")
        if a.hasSuffix("VEVO") { a = String(a.dropLast(4)) }
        return a.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Letras ya buscadas (también las que no existen), para no repetir la búsqueda.
private actor LyricsCache {
    struct Entry { let value: Lyrics? }
    private var entries: [String: Entry] = [:]

    func get(_ key: String) -> Entry? { entries[key] }

    func set(_ key: String, _ value: Lyrics?) {
        if entries.count > 60 { entries.removeAll() }
        entries[key] = Entry(value: value)
    }
}
