import Foundation
import MediaPlayer

/// Lista sugerida según la canción que suena: canciones del iPhone del mismo artista o del
/// mismo género, mezcladas con las parecidas de YouTube Music (mismo estilo).
/// Sin conexión quedan solo las del iPhone.
enum SuggestionMix {

    /// Encabezado de la lista.
    static func title(for seed: MediaItem) -> String {
        if let genre = genre(of: seed), !genre.isEmpty { return "Más \(genre) para ti" }
        return "Parecidas a «\(seed.title)»"
    }

    /// Canciones del iPhone parecidas: primero del mismo artista, después del mismo género.
    static func fromLibrary(like seed: MediaItem, limit: Int = 12) -> [MediaItem] {
        guard !seed.isLive else { return [] }
        let tracks = LibraryStore.shared.allTracks
        guard !tracks.isEmpty else { return [] }
        let artist = normalized(seed.artist)
        let seedGenre = genre(of: seed).map(normalized) ?? ""
        var sameArtist: [Track] = []
        var sameGenre: [Track] = []
        for track in tracks where track.id != seed.ref {
            if !artist.isEmpty && normalized(track.artist) == artist {
                sameArtist.append(track)
            } else if !seedGenre.isEmpty, let g = genre(of: track), normalized(g) == seedGenre {
                sameGenre.append(track)
            }
        }
        let artistPart = Array(sameArtist.shuffled().prefix(limit / 3))
        let genrePart = Array(sameGenre.shuffled().prefix(limit - artistPart.count))
        return MediaItem.list(artistPart + genrePart)
    }

    /// Intercala: dos de YouTube Music, una del iPhone… (y al final lo que sobre).
    static func merge(online: [MediaItem], local: [MediaItem]) -> [MediaItem] {
        var result: [MediaItem] = []
        var o = online.makeIterator()
        var l = local.makeIterator()
        var onlineLeft = true
        var localLeft = true
        while onlineLeft || localLeft {
            for _ in 0..<2 {
                if let next = o.next() { result.append(next) } else { onlineLeft = false }
            }
            if let next = l.next() { result.append(next) } else { localLeft = false }
        }
        return result
    }

    // MARK: - Género

    private static var genreCache: [UInt64: String] = [:]

    static func genre(of item: MediaItem) -> String? {
        guard item.kind == .local, let track = item.track else { return nil }
        return genre(of: track)
    }

    static func genre(of track: Track) -> String? {
        guard case .library(let pid) = track.origin else { return nil }
        if let cached = genreCache[pid] { return cached.isEmpty ? nil : cached }
        let value = (LibraryStore.shared.itemsByID[pid]?.genre ?? "").trimmingCharacters(in: .whitespaces)
        genreCache[pid] = value
        return value.isEmpty ? nil : value
    }

    /// "Bad Bunny - Topic", "BadBunnyVEVO" y "bad bunny" cuentan como el mismo artista.
    static func normalized(_ s: String) -> String {
        var t = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        for junk in [" - topic", "vevo", "official", "oficial", "artista desconocido", "unknown artist"] {
            t = t.replacingOccurrences(of: junk, with: "")
        }
        return t.filter { $0.isLetter || $0.isNumber }
    }
}
