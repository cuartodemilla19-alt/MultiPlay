import Foundation

/// Un álbum para el Cover Flow: canciones de tu música o de YouTube con el mismo álbum y artista.
struct Album: Identifiable, Hashable {
    enum Origin: String, Identifiable {
        case local, youtube
        var id: String { rawValue }
    }

    let id: String
    let origin: Origin
    let title: String
    let artist: String
    var local: [Song] = []
    var online: [YouTubeSong] = []
    /// Ids de sus canciones (para saber al momento si suena una de este álbum).
    var ids: Set<String> = []

    func contains(_ id: String?) -> Bool {
        guard let id else { return false }
        return ids.isEmpty ? tracks.contains { $0.id == id } : ids.contains(id)
    }

    var count: Int { origin == .local ? local.count : online.count }

    /// La carátula: la de la primera canción que tenga.
    var cover: ArtworkSource {
        switch origin {
        case .local: return .song(local.first)
        case .youtube: return .url(online.first(where: { $0.thumbnailURL != nil })?.thumbnailURL)
        }
    }

    var duration: Double {
        origin == .local ? local.reduce(0) { $0 + $1.duration } : online.reduce(0) { $0 + $1.duration }
    }

    /// Las canciones, para la cara de atrás de la carátula.
    var tracks: [(id: String, title: String, artist: String, duration: Double)] {
        origin == .local
            ? local.map { ($0.id, $0.title, $0.artist, $0.duration) }
            : online.map { ($0.id, $0.title, $0.artist, $0.duration) }
    }

    /// Pone el álbum desde la canción `start`.
    func play(from start: Int = 0, shuffled: Bool = false) {
        switch origin {
        case .local:
            let playable = local.filter(\.isPlayable)
            guard !playable.isEmpty else { return }
            if shuffled {
                LocalPlayer.shared.play(playable, startAt: Int.random(in: 0..<playable.count), shuffled: true)
            } else {
                let id = local.indices.contains(start) ? local[start].id : playable[0].id
                LocalPlayer.shared.play(playable, startAt: playable.firstIndex { $0.id == id } ?? 0)
            }
        case .youtube:
            guard !online.isEmpty else { return }
            YouTubePlayer.shared.play(shuffled ? online.shuffled() : online,
                                      startAt: shuffled ? 0 : min(max(start, 0), online.count - 1), radio: false)
        }
    }

    static func == (a: Album, b: Album) -> Bool { a.id == b.id && a.count == b.count }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// Agrupa canciones en álbumes.
enum AlbumIndex {
    static let singlesTitle = "Sencillos"

    private static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Tu música. Las canciones sin álbum se juntan en «Sencillos» de su artista.
    static func local(_ songs: [Song]) -> [Album] {
        var groups: [String: Album] = [:]
        var order: [String] = []
        for song in songs {
            let artist = song.albumArtist.isEmpty ? song.artist : song.albumArtist
            let title = song.album.isEmpty ? singlesTitle : song.album
            let id = "l:" + key(title) + "|" + key(artist)
            if groups[id] == nil {
                groups[id] = Album(id: id, origin: .local, title: title, artist: artist)
                order.append(id)
            }
            groups[id]?.local.append(song)
        }
        return order.compactMap { id in
            guard var album = groups[id] else { return nil }
            album.local.sort { a, b in
                if a.track != b.track { return (a.track == 0 ? Int.max : a.track) < (b.track == 0 ? Int.max : b.track) }
                return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            }
            album.ids = Set(album.local.map(\.id))
            return album
        }
        .sorted(by: ordered)
    }

    /// YouTube: lo que tienes (Me gusta, listas, lo reciente), agrupado por el álbum que da YouTube Music.
    static func youtube(_ songs: [YouTubeSong]) -> [Album] {
        var groups: [String: Album] = [:]
        var order: [String] = []
        var seen = Set<String>()
        for song in songs where !song.album.isEmpty && seen.insert(song.id).inserted {
            let id = "y:" + key(song.album) + "|" + key(song.artist)
            if groups[id] == nil {
                groups[id] = Album(id: id, origin: .youtube, title: song.album, artist: song.artist)
                order.append(id)
            }
            groups[id]?.online.append(song)
        }
        return order.compactMap { id -> Album? in
            guard var album = groups[id] else { return nil }
            album.ids = Set(album.online.map(\.id))
            return album
        }
        .sorted(by: ordered)
    }

    /// Por artista y después por título; los «Sencillos» al final de cada artista.
    static func ordered(_ a: Album, _ b: Album) -> Bool {
        let byArtist = a.artist.localizedCaseInsensitiveCompare(b.artist)
        if byArtist != .orderedSame { return byArtist == .orderedAscending }
        if (a.title == singlesTitle) != (b.title == singlesTitle) { return b.title == singlesTitle }
        return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
    }

    /// Todas las canciones de YouTube que tienes guardadas.
    static var youtubeSongs: [YouTubeSong] {
        YouTubeLibrary.shared.favorites
            + PlaylistStore.shared.lists.flatMap(\.songs)
            + ListeningStats.shared.topSongs
            + YouTubeLibrary.shared.recent
    }

    /// Posición del primer álbum de cada letra (para saltar con el índice A–Z).
    static func letters(_ albums: [Album]) -> [(letter: String, index: Int)] {
        var result: [(String, Int)] = []
        for (i, album) in albums.enumerated() {
            let first = key(album.artist).first.map { $0.isLetter ? String($0).uppercased() : "#" } ?? "#"
            if result.last?.0 != first { result.append((first, i)) }
        }
        return result
    }
}
