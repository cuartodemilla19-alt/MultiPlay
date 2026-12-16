import SwiftUI

/// Cualquier cosa que se pueda reproducir, venga de donde venga.
/// Las playlists, la cola, "Me gusta" y el historial guardan `MediaItem`,
/// así una misma lista puede mezclar música del iPhone, YouTube, SoundCloud, radio y enlaces.
struct MediaItem: Identifiable, Hashable, Codable {
    enum Kind: String, Codable, CaseIterable {
        case local, youtube, soundcloud, radio, url
    }

    let kind: Kind
    /// local: id del Track · youtube: videoId · soundcloud/radio/url: dirección.
    let ref: String
    var title: String
    var artist: String
    var album: String = ""
    var duration: Double = 0
    /// Carátula remota (vacía para la música del iPhone, que la lee del archivo).
    var artwork: String = ""

    var id: String { kind.rawValue + "|" + ref }
    var artworkURL: URL? { artwork.isEmpty ? nil : URL(string: artwork) }
    var isLive: Bool { kind == .radio }

    var subtitle: String {
        if album.isEmpty || artist.isEmpty { return artist.isEmpty ? kind.label : artist }
        return "\(artist) · \(album)"
    }

    /// Enlace para compartir.
    var shareURL: URL? {
        switch kind {
        case .youtube: return URL(string: "https://music.youtube.com/watch?v=\(ref)")
        case .soundcloud, .url, .radio: return URL(string: ref)
        case .local: return nil
        }
    }

    var track: Track? { kind == .local ? LibraryStore.shared.track(id: ref) : nil }
}

extension MediaItem {
    init(track: Track) {
        self.init(kind: .local, ref: track.id, title: track.title, artist: track.artist,
                  album: track.album, duration: track.duration)
    }

    init(song: YouTubeSong) {
        self.init(kind: .youtube, ref: song.id, title: song.title, artist: song.artist,
                  album: song.album, duration: song.duration, artwork: song.thumbnail)
    }

    static func list(_ tracks: [Track]) -> [MediaItem] { tracks.map(MediaItem.init(track:)) }
    static func list(_ songs: [YouTubeSong]) -> [MediaItem] { songs.map(MediaItem.init(song:)) }
}

extension MediaItem.Kind {
    var label: String {
        switch self {
        case .local: return "iPhone"
        case .youtube: return "YouTube"
        case .soundcloud: return "SoundCloud"
        case .radio: return "Radio"
        case .url: return "Enlace"
        }
    }

    var icon: String {
        switch self {
        case .local: return "iphone"
        case .youtube: return "play.rectangle.fill"
        case .soundcloud: return "cloud.fill"
        case .radio: return "antenna.radiowaves.left.and.right"
        case .url: return "link"
        }
    }

    var color: Color {
        switch self {
        case .local: return Theme.cyan
        case .youtube: return Color(red: 1.0, green: 0.27, blue: 0.23)
        case .soundcloud: return Color(red: 1.0, green: 0.47, blue: 0.0)
        case .radio: return Color(red: 0.66, green: 0.42, blue: 1.0)
        case .url: return Color(white: 0.75)
        }
    }

    /// Motor que lo reproduce.
    var backend: Player.Backend {
        switch self {
        case .youtube: return .youtube
        case .soundcloud: return .soundcloud
        case .local, .radio, .url: return .native
        }
    }
}
