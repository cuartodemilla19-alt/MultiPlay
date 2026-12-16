import Foundation

/// Canción (o vídeo) de YouTube que la app reproduce desde su propia interfaz.
struct YouTubeSong: Identifiable, Hashable, Codable {
    let id: String          // videoId
    let title: String
    let artist: String
    let album: String
    let duration: Double    // segundos; 0 = desconocida
    let thumbnail: String

    var thumbnailURL: URL? { URL(string: thumbnail) }
    var subtitle: String { album.isEmpty ? artist : "\(artist) · \(album)" }
}

/// Búsqueda sin navegador con la API interna de YouTube Music (la misma que usa su web).
/// Si YouTube Music falla, busca vídeos en YouTube normal.
enum YouTubeSearch {
    enum SearchError: LocalizedError {
        case badResponse
        var errorDescription: String? { "YouTube no respondió. Revisa tu conexión." }
    }

    static func search(_ query: String) async throws -> [YouTubeSong] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        if let songs = try? await musicSongs(q), !songs.isEmpty { return songs }
        return try await videos(q)
    }

    // MARK: - YouTube Music (filtro "Canciones")

    static func musicSongs(_ query: String) async throws -> [YouTubeSong] {
        let json = try await post("https://music.youtube.com/youtubei/v1/search?prettyPrint=false",
                                  origin: "https://music.youtube.com",
                                  client: ["clientName": "WEB_REMIX", "clientVersion": "1.20250101.01.00"],
                                  body: ["query": query, "params": "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"])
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

        // "Artista • Álbum • 3:45" (a veces con "Canción • " delante)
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

    static func suggestions(_ query: String) async -> [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2,
              let json = try? await post("https://music.youtube.com/youtubei/v1/music/get_search_suggestions?prettyPrint=false",
                                         origin: "https://music.youtube.com",
                                         client: ["clientName": "WEB_REMIX", "clientVersion": "1.20250101.01.00"],
                                         body: ["input": q]) else { return [] }
        var result: [String] = []
        collect(json, key: "searchSuggestionRenderer") { r in
            let runs = dig(r, "suggestion", "runs") as? [[String: Any]] ?? []
            let text = runs.compactMap { $0["text"] as? String }.joined()
            if !text.isEmpty && !result.contains(text) { result.append(text) }
        }
        return Array(result.prefix(6))
    }

    // MARK: - Radio de una canción (canciones parecidas, como en YouTube Music)

    static func radio(for videoID: String) async throws -> [YouTubeSong] {
        guard isValidID(videoID) else { return [] }
        let json = try await post("https://music.youtube.com/youtubei/v1/next?prettyPrint=false",
                                  origin: "https://music.youtube.com",
                                  client: ["clientName": "WEB_REMIX", "clientVersion": "1.20250101.01.00"],
                                  body: ["videoId": videoID, "playlistId": "RDAMVM\(videoID)", "isAudioOnly": true])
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

    // MARK: - YouTube (filtro "Vídeos"), de respaldo

    static func videos(_ query: String) async throws -> [YouTubeSong] {
        let json = try await post("https://www.youtube.com/youtubei/v1/search?prettyPrint=false",
                                  origin: "https://www.youtube.com",
                                  client: ["clientName": "WEB", "clientVersion": "2.20250101.00.00"],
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

    private static func post(_ url: String,
                             origin: String,
                             client: [String: String],
                             body: [String: Any]) async throws -> Any {
        guard let u = URL(string: url) else { throw SearchError.badResponse }
        var request = URLRequest(url: u)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(origin, forHTTPHeaderField: "Origin")
        request.setValue(origin + "/", forHTTPHeaderField: "Referer")

        var context: [String: Any] = client
        context["hl"] = Locale.current.language.languageCode?.identifier ?? "es"
        context["gl"] = Locale.current.region?.identifier ?? "US"
        var payload = body
        payload["context"] = ["client": context]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SearchError.badResponse }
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
