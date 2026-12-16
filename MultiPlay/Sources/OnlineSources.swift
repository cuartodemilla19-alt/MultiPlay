import Foundation

/// Emisoras de radio de todo el mundo (radio-browser.info, base de datos abierta y gratuita).
enum RadioBrowser {
    private static let base = "https://all.api.radio-browser.info/json/stations/search"

    static func search(_ query: String) async throws -> [MediaItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return try await fetch([URLQueryItem(name: "name", value: q)])
    }

    /// Las más escuchadas del país del iPhone.
    static func popular(country: String? = Locale.current.region?.identifier) async throws -> [MediaItem] {
        var items: [URLQueryItem] = []
        if let country, !country.isEmpty { items.append(URLQueryItem(name: "countrycode", value: country)) }
        return try await fetch(items, limit: 24)
    }

    private static func fetch(_ query: [URLQueryItem], limit: Int = 30) async throws -> [MediaItem] {
        guard var comps = URLComponents(string: base) else { return [] }
        comps.queryItems = query + [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "hidebroken", value: "true"),
            URLQueryItem(name: "order", value: "clickcount"),
            URLQueryItem(name: "reverse", value: "true")
        ]
        guard let url = comps.url else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("MultiPlay/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        return list.compactMap { s -> MediaItem? in
            guard let name = (s["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                  let stream = (s["url_resolved"] as? String) ?? (s["url"] as? String),
                  stream.hasPrefix("http"), seen.insert(stream).inserted else { return nil }
            let country = s["country"] as? String ?? ""
            let tags = (s["tags"] as? String ?? "").split(separator: ",").prefix(2).joined(separator: ", ")
            var favicon = s["favicon"] as? String ?? ""
            if favicon.hasPrefix("http://") { favicon = "https://" + favicon.dropFirst(7) }
            let detail = [country, tags].filter { !$0.isEmpty }.joined(separator: " · ")
            return MediaItem(kind: .radio, ref: stream, title: name, artist: detail.isEmpty ? "Radio" : detail,
                             artwork: favicon)
        }
    }
}

/// Convierte un enlace pegado (YouTube, SoundCloud, audio directo o emisora) en un MediaItem.
enum LinkResolver {
    enum Failure: LocalizedError {
        case noLink, unsupported
        var errorDescription: String? {
            switch self {
            case .noLink: return "No encuentro ningún enlace en el texto."
            case .unsupported: return "Ese enlace no se puede reproducir."
            }
        }
    }

    static func firstURL(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = URL(string: trimmed), direct.scheme?.hasPrefix("http") == true { return direct }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        return detector.firstMatch(in: trimmed, options: [], range: range)?.url
    }

    static func youtubeID(from url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        var id: String?
        if host.contains("youtu.be") {
            id = url.pathComponents.dropFirst().first
        } else if host.contains("youtube.com") {
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if let v = comps?.queryItems?.first(where: { $0.name == "v" })?.value {
                id = v
            } else {
                let parts = url.pathComponents
                if let i = parts.firstIndex(where: { ["shorts", "live", "embed"].contains($0) }), i + 1 < parts.count {
                    id = parts[i + 1]
                }
            }
        }
        guard let found = id, YouTubeSearch.isValidID(found) else { return nil }
        return found
    }

    static func resolve(_ text: String) async throws -> MediaItem {
        guard let url = firstURL(in: text) else { throw Failure.noLink }
        let host = url.host?.lowercased() ?? ""

        if let id = youtubeID(from: url) {
            let watch = "https://www.youtube.com/watch?v=\(id)"
            let meta = await oembed("https://www.youtube.com/oembed?format=json&url=" + encode(watch))
            let author = (meta?["author_name"] as? String ?? "").replacingOccurrences(of: " - Topic", with: "")
            return MediaItem(kind: .youtube, ref: id,
                             title: meta?["title"] as? String ?? "Vídeo de YouTube",
                             artist: author,
                             artwork: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
        }

        if host.contains("soundcloud.com") {
            var target = url
            if host.hasPrefix("on.") || host.hasPrefix("m.") || host.hasPrefix("api.") {
                // Enlaces cortos de la app: se sigue la redirección.
                if let (_, response) = try? await URLSession.shared.data(from: url), let final = response.url {
                    target = final
                }
            }
            var comps = URLComponents(url: target, resolvingAgainstBaseURL: false)
            comps?.query = nil
            comps?.host = "soundcloud.com"
            let clean = comps?.url?.absoluteString ?? target.absoluteString
            guard let meta = await oembed("https://soundcloud.com/oembed?format=json&url=" + encode(clean)) else {
                throw Failure.unsupported
            }
            let author = meta["author_name"] as? String ?? ""
            var title = meta["title"] as? String ?? "SoundCloud"
            if !author.isEmpty, title.hasSuffix(" by \(author)") { title = String(title.dropLast(author.count + 4)) }
            return MediaItem(kind: .soundcloud, ref: clean, title: title, artist: author,
                             artwork: meta["thumbnail_url"] as? String ?? "")
        }

        guard url.scheme?.hasPrefix("http") == true else { throw Failure.unsupported }
        let name = (url.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? "")
            .replacingOccurrences(of: "_", with: " ")
        let audioExt: Set<String> = ["mp3", "m4a", "aac", "wav", "flac", "ogg", "opus", "m3u8"]
        let isFile = audioExt.contains(url.pathExtension.lowercased())
        return MediaItem(kind: isFile ? .url : .radio, ref: url.absoluteString,
                         title: name.isEmpty || name == "/" ? (url.host ?? "Enlace") : name,
                         artist: url.host ?? "")
    }

    private static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static func oembed(_ s: String) async -> [String: Any]? {
        guard let url = URL(string: s),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

// MARK: - Letras sincronizadas (LRCLIB, gratuito y abierto)

struct LyricLine: Identifiable, Hashable {
    let id: Int
    let time: Double
    let text: String
}

struct Lyrics {
    let lines: [LyricLine]
    let plain: String
    var isSynced: Bool { !lines.isEmpty }

    func index(at t: Double) -> Int? {
        guard isSynced else { return nil }
        var found: Int?
        for line in lines {
            if line.time <= t + 0.25 { found = line.id } else { break }
        }
        return found
    }
}

enum LyricsService {
    private static var cache: [String: Lyrics] = [:]
    private static var misses = Set<String>()

    static func lyrics(for item: MediaItem) async -> Lyrics? {
        if let hit = await MainActor.run(body: { cache[item.id] }) { return hit }
        guard !item.isLive else { return nil }

        var title = item.title
        var artist = item.artist.replacingOccurrences(of: " - Topic", with: "")
        // Vídeos con el formato "Artista - Canción".
        if item.kind != .local, item.album.isEmpty, title.contains(" - ") {
            let parts = title.components(separatedBy: " - ")
            if parts.count >= 2 {
                artist = parts[0]
                title = parts.dropFirst().joined(separator: " - ")
            }
        }
        let cleanTitle = clean(title)
        let mainArtist = artist.components(separatedBy: CharacterSet(charactersIn: ",&"))
            .first?.components(separatedBy: " feat").first?
            .trimmingCharacters(in: .whitespaces) ?? artist

        var result = await get(track: cleanTitle, artist: mainArtist, duration: item.duration)
        if result == nil { result = await search(track: cleanTitle, artist: mainArtist, duration: item.duration) }
        if result == nil, cleanTitle != title { result = await search(track: title, artist: mainArtist, duration: item.duration) }
        let final = result
        await MainActor.run {
            if let final { cache[item.id] = final } else { misses.insert(item.id) }
        }
        return final
    }

    private static func clean(_ title: String) -> String {
        var t = title
        let patterns = [#"\s*[\(\[][^\)\]]*(official|oficial|video|vídeo|audio|lyric|letra|visualizer|visualiser|hd|4k|mv|remaster)[^\)\]]*[\)\]]"#,
                        #"\s*\|.*$"#]
        for p in patterns {
            t = t.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func request(_ path: String, _ query: [URLQueryItem]) async -> Any? {
        guard var comps = URLComponents(string: "https://lrclib.net/api/" + path) else { return nil }
        comps.queryItems = query
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        req.setValue("MultiPlay/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private static func get(track: String, artist: String, duration: Double) async -> Lyrics? {
        var q = [URLQueryItem(name: "track_name", value: track), URLQueryItem(name: "artist_name", value: artist)]
        if duration > 0 { q.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        guard let obj = await request("get", q) as? [String: Any] else { return nil }
        return parse(obj)
    }

    private static func search(track: String, artist: String, duration: Double) async -> Lyrics? {
        var q = [URLQueryItem(name: "track_name", value: track)]
        if !artist.isEmpty { q.append(URLQueryItem(name: "artist_name", value: artist)) }
        guard let list = await request("search", q) as? [[String: Any]], !list.isEmpty else { return nil }
        func gap(_ o: [String: Any]) -> Double {
            guard duration > 0, let d = o["duration"] as? Double else { return 0 }
            return abs(d - duration)
        }
        let candidates = list.filter { gap($0) < 8 }
        let synced = candidates.first { ($0["syncedLyrics"] as? String)?.isEmpty == false }
        guard let best = synced ?? candidates.first else { return nil }
        return parse(best)
    }

    private static func parse(_ o: [String: Any]) -> Lyrics? {
        let synced = o["syncedLyrics"] as? String ?? ""
        let plain = o["plainLyrics"] as? String ?? ""
        var lines: [LyricLine] = []
        if !synced.isEmpty, let regex = try? NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]"#) {
            var entries: [(Double, String)] = []
            for raw in synced.components(separatedBy: "\n") {
                let ns = raw as NSString
                let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
                guard let last = matches.last else { continue }
                let text = ns.substring(from: last.range.location + last.range.length)
                    .trimmingCharacters(in: .whitespaces)
                for m in matches {
                    let min = Double(ns.substring(with: m.range(at: 1))) ?? 0
                    let sec = Double(ns.substring(with: m.range(at: 2))) ?? 0
                    entries.append((min * 60 + sec, text))
                }
            }
            entries.sort { $0.0 < $1.0 }
            lines = entries.enumerated().map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
        }
        if lines.isEmpty && plain.isEmpty { return nil }
        return Lyrics(lines: lines, plain: plain)
    }
}
