import Foundation

/// Canción de YouTube que la app reproduce desde su propia interfaz.
struct YouTubeSong: Identifiable, Hashable, Codable {
    let id: String          // videoId
    let title: String
    let artist: String
    let album: String
    let duration: Double    // segundos; 0 = desconocida
    let thumbnail: String

    var thumbnailURL: URL? { URL(string: thumbnail) }
    var subtitle: String {
        var parts = [artist]
        if duration > 0 { parts.append(Theme.time(duration)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Lo que necesita el reproductor (player.js) para la cola y la pantalla bloqueada.
    var playerItem: [String: String] {
        ["id": id, "title": title, "artist": artist, "album": album, "artwork": thumbnail]
    }
}

/// Búsqueda sin navegador con la API interna de YouTube Music (la misma que usa su web).
/// Si YouTube Music no da canciones, busca vídeos en YouTube normal.
enum YouTubeSearch {
    enum SearchError: LocalizedError {
        case badResponse(Int)
        var errorDescription: String? { "Unlimited no respondió. Revisa tu conexión." }
    }

    /// Versión del cliente web de YouTube Music (probada en diciembre de 2026).
    static var musicClientVersion = "1.20261213.16.00"

    static func search(_ query: String) async throws -> [YouTubeSong] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        do {
            let songs = try await musicSongs(q)
            if !songs.isEmpty { return songs }
        } catch {
            Log.add("Búsqueda en YouTube Music falló: \(error.localizedDescription)")
        }
        return try await videos(q)
    }

    // MARK: - YouTube Music (filtro «Canciones»)

    static func musicSongs(_ query: String) async throws -> [YouTubeSong] {
        let json = try await music("search", body: ["query": query, "params": "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"])
        return parseSearch(json)
    }

    static func parseSearch(_ json: Any) -> [YouTubeSong] {
        var songs: [YouTubeSong] = []
        collect(json, key: "musicResponsiveListItemRenderer") { renderer in
            if let song = parseMusicItem(renderer) { songs.append(song) }
        }
        return unique(songs)
    }

    private static func parseMusicItem(_ r: [String: Any]) -> YouTubeSong? {
        let columns = r["flexColumns"] as? [[String: Any]] ?? []
        func runs(_ i: Int) -> [[String: Any]] {
            guard columns.indices.contains(i),
                  let column = columns[i]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
                  let text = column["text"] as? [String: Any] else { return [] }
            return text["runs"] as? [[String: Any]] ?? []
        }

        let titleRuns = runs(0)
        guard let title = titleRuns.first?["text"] as? String else { return nil }
        var videoId = (r["playlistItemData"] as? [String: Any])?["videoId"] as? String
        if videoId == nil,
           let endpoint = titleRuns.first?["navigationEndpoint"] as? [String: Any],
           let watch = endpoint["watchEndpoint"] as? [String: Any] {
            videoId = watch["videoId"] as? String
        }
        guard let id = videoId, isValidID(id) else { return nil }

        // «Artista • Álbum • 3:45» (a veces con «Canción • » delante)
        let subtitle = runs(1).compactMap { $0["text"] as? String }.joined()
        var parts = subtitle.components(separatedBy: "•")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var duration: Double = 0
        if let last = parts.last, let d = parseDuration(last) {
            duration = d
            parts.removeLast()
        }
        let typeLabels: Set<String> = ["Canción", "Song", "Vídeo", "Video", "Episodio", "Episode"]
        if let first = parts.first, typeLabels.contains(first) { parts.removeFirst() }

        let thumbs = dig(r, "thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails") as? [[String: Any]] ?? []
        let thumb = (thumbs.last?["url"] as? String).map { upscale($0) } ?? "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"

        return YouTubeSong(id: id,
                           title: title,
                           artist: parts.first ?? "",
                           album: parts.count > 1 ? parts[1] : "",
                           duration: duration,
                           thumbnail: thumb)
    }

    // MARK: - Sugerencias mientras escribes

    /// Lo que YouTube Music propone para un texto a medio escribir: búsquedas, artistas y canciones.
    struct Suggestions: Equatable {
        var texts: [String] = []
        var artists: [String] = []
        var songs: [YouTubeSong] = []
        var isEmpty: Bool { texts.isEmpty && artists.isEmpty && songs.isEmpty }
    }

    static func suggestions(_ input: String) async throws -> Suggestions {
        let q = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Suggestions() }
        let json = try await music("music/get_search_suggestions", body: ["input": q])
        return parseSuggestions(json)
    }

    static func parseSuggestions(_ json: Any) -> Suggestions {
        var result = Suggestions()
        collect(json, key: "searchSuggestionRenderer") { r in
            let text = ((dig(r, "suggestion", "runs") as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined()
            if !text.isEmpty, !result.texts.contains(text) { result.texts.append(text) }
        }
        collect(json, key: "musicResponsiveListItemRenderer") { r in
            let columns = (r["flexColumns"] as? [[String: Any]] ?? []).map { column -> [[String: Any]] in
                (dig(column, "musicResponsiveListItemFlexColumnRenderer", "text", "runs") as? [[String: Any]]) ?? []
            }
            func text(_ i: Int) -> String {
                columns.indices.contains(i) ? columns[i].compactMap { $0["text"] as? String }.joined() : ""
            }
            let title = text(0)
            guard !title.isEmpty else { return }
            let watchID = (dig(r, "navigationEndpoint", "watchEndpoint", "videoId") as? String)
                ?? (dig(r, "playlistItemData", "videoId") as? String)
                ?? (columns.first?.first).flatMap { dig($0, "navigationEndpoint", "watchEndpoint", "videoId") as? String }
            let parts = text(1).components(separatedBy: "•")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if let id = watchID, isValidID(id) {
                // «Canción • Artista • 551 M reproducciones» y el álbum en la tercera columna
                let noise = ["reproducciones", "visualizaciones", "plays", "views", "usuarios"]
                let typeLabels: Set<String> = ["Canción", "Song", "Vídeo", "Video", "Episodio", "Episode"]
                let info = parts.filter { part in !typeLabels.contains(part) && !noise.contains { part.lowercased().contains($0) } }
                var duration: Double = 0
                if let last = info.last, let d = parseDuration(last) { duration = d }
                let thumbs = dig(r, "thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails") as? [[String: Any]] ?? []
                let thumb = (thumbs.last?["url"] as? String).map { upscale($0) } ?? "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"
                let song = YouTubeSong(id: id, title: title, artist: info.first ?? "", album: text(2),
                                       duration: duration, thumbnail: thumb)
                if !result.songs.contains(where: { $0.id == id }) { result.songs.append(song) }
            } else {
                // Artista («148 M usuarios mensuales»); los álbumes y listas («Álbum • …») no se proponen.
                let kinds = ["Álbum", "Album", "EP", "Sencillo", "Single", "Lista", "Playlist", "Episodio", "Podcast", "Vídeo", "Video"]
                if !kinds.contains(where: { parts.first == $0 }), !result.artists.contains(title) {
                    result.artists.append(title)
                }
            }
        }
        return result
    }

    // MARK: - Radio de una canción (canciones parecidas, como en YouTube Music)

    static func radio(for videoID: String) async throws -> [YouTubeSong] {
        guard isValidID(videoID) else { return [] }
        let json = try await music("next", body: ["videoId": videoID, "playlistId": "RDAMVM\(videoID)", "isAudioOnly": true])
        return parseRadio(json)
    }

    static func parseRadio(_ json: Any) -> [YouTubeSong] {
        var songs: [YouTubeSong] = []
        collect(json, key: "playlistPanelVideoRenderer") { r in
            guard let id = r["videoId"] as? String, isValidID(id) else { return }
            let title = (dig(r, "title", "runs") as? [[String: Any]])?.first?["text"] as? String ?? ""
            let byline = (dig(r, "longBylineText", "runs") as? [[String: Any]] ?? [])
                .compactMap { $0["text"] as? String }.joined()
            let parts = byline.components(separatedBy: "•")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let length = (dig(r, "lengthText", "runs") as? [[String: Any]])?.first?["text"] as? String
            let thumbs = dig(r, "thumbnail", "thumbnails") as? [[String: Any]] ?? []
            let thumb = (thumbs.last?["url"] as? String).map { upscale($0) } ?? "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"
            songs.append(YouTubeSong(id: id,
                                     title: title,
                                     artist: parts.first ?? "",
                                     album: parts.count > 2 ? parts[1] : "",
                                     duration: length.flatMap { parseDuration($0) } ?? 0,
                                     thumbnail: thumb))
        }
        return unique(songs)
    }

    // MARK: - YouTube (filtro «Vídeos»), de respaldo

    static func videos(_ query: String) async throws -> [YouTubeSong] {
        let json = try await post("https://www.youtube.com/youtubei/v1/search?prettyPrint=false",
                                  origin: "https://www.youtube.com",
                                  client: ["clientName": "WEB", "clientVersion": "2.20261215.01.00"],
                                  body: ["query": query, "params": "EgIQAQ%3D%3D"])
        var songs: [YouTubeSong] = []
        collect(json, key: "videoRenderer") { r in
            guard let id = r["videoId"] as? String, isValidID(id) else { return }
            let title = (dig(r, "title", "runs") as? [[String: Any]])?.first?["text"] as? String ?? ""
            let owner = (dig(r, "ownerText", "runs") as? [[String: Any]])?.first?["text"] as? String ?? ""
            let length = dig(r, "lengthText", "simpleText") as? String
            songs.append(YouTubeSong(id: id,
                                     title: title,
                                     artist: owner,
                                     album: "",
                                     duration: length.flatMap { parseDuration($0) } ?? 0,
                                     thumbnail: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"))
        }
        return unique(songs)
    }

    // MARK: - Utilidades

    private static func music(_ endpoint: String, body: [String: Any]) async throws -> Any {
        try await post("https://music.youtube.com/youtubei/v1/\(endpoint)?prettyPrint=false",
                       origin: "https://music.youtube.com",
                       client: ["clientName": "WEB_REMIX", "clientVersion": musicClientVersion],
                       body: body)
    }

    private static func post(_ url: String,
                             origin: String,
                             client: [String: String],
                             body: [String: Any]) async throws -> Any {
        guard let u = URL(string: url), u.scheme == "https" else { throw SearchError.badResponse(0) }
        await RequestLimiter.youtube.acquire()
        var request = URLRequest(url: u)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(origin, forHTTPHeaderField: "Origin")
        request.setValue(origin + "/", forHTTPHeaderField: "Referer")

        var context: [String: Any] = client
        context["hl"] = Locale.current.language.languageCode?.identifier ?? "es"
        context["gl"] = Locale.current.region?.identifier ?? "ES"
        var payload = body
        payload["context"] = ["client": context]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw SearchError.badResponse(status) }
        return try JSONSerialization.jsonObject(with: data)
    }

    /// Recorre el JSON y llama a `visit` con cada objeto guardado bajo `key`.
    private static func collect(_ node: Any, key: String, _ visit: ([String: Any]) -> Void) {
        if let dict = node as? [String: Any] {
            for (k, v) in dict {
                if k == key, let object = v as? [String: Any] {
                    visit(object)
                } else {
                    collect(v, key: key, visit)
                }
            }
        } else if let array = node as? [Any] {
            for v in array { collect(v, key: key, visit) }
        }
    }

    private static func dig(_ node: Any, _ path: String...) -> Any? {
        var current: Any? = node
        for key in path { current = (current as? [String: Any])?[key] }
        return current
    }

    static func parseDuration(_ text: String) -> Double? {
        let parts = text.split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var total = 0.0
        for part in parts {
            guard part.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Double(part) else { return nil }
            total = total * 60 + n
        }
        return total
    }

    /// Carátulas cuadradas de YouTube Music en alta resolución.
    private static func upscale(_ url: String) -> String {
        url.replacingOccurrences(of: #"=w\d+-h\d+"#, with: "=w544-h544", options: .regularExpression)
    }

    static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 20 &&
            id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    private static func unique(_ songs: [YouTubeSong]) -> [YouTubeSong] {
        var seen = Set<String>()
        return songs.filter { seen.insert($0.id).inserted }
    }
}

/// Lo escuchado recientemente y las favoritas de YouTube (se guardan en el móvil).
final class YouTubeLibrary: ObservableObject {
    static let shared = YouTubeLibrary()

    @Published private(set) var recent: [YouTubeSong] = []
    @Published private(set) var favorites: [YouTubeSong] = []

    private let defaults: UserDefaults
    private let recentKey = "yt.recent.v1"
    private let favoritesKey = "yt.favorites.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        Persist.flush()
        recent = load(recentKey)
        favorites = load(favoritesKey)
    }

    func remember(_ song: YouTubeSong) {
        var list = recent.filter { $0.id != song.id }
        list.insert(song, at: 0)
        recent = Array(list.prefix(40))
        save(recent, recentKey)
    }

    func isFavorite(_ song: YouTubeSong?) -> Bool {
        guard let song else { return false }
        return favorites.contains { $0.id == song.id }
    }

    func toggleFavorite(_ song: YouTubeSong) {
        if isFavorite(song) {
            favorites.removeAll { $0.id == song.id }
        } else {
            favorites.insert(song, at: 0)
        }
        save(favorites, favoritesKey)
    }

    func clearRecent() {
        recent = []
        save(recent, recentKey)
    }

    private func load(_ key: String) -> [YouTubeSong] {
        guard let data = defaults.data(forKey: key),
              let songs = try? JSONDecoder().decode([YouTubeSong].self, from: data) else { return [] }
        return songs
    }

    private func save(_ songs: [YouTubeSong], _ key: String) {
        Persist.save(songs, forKey: key, in: defaults)
    }
}
