import SwiftUI

enum Theme {
    static let indigo = Color(red: 0.31, green: 0.27, blue: 0.90)
    static let cyan = Color(red: 0.02, green: 0.71, blue: 0.83)
    static let background = Color(red: 0.043, green: 0.043, blue: 0.078)
    static let card = Color.white.opacity(0.06)
    static let gradient = LinearGradient(colors: [indigo, cyan], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func color(for source: AudioSource) -> Color {
        switch source {
        case .local: return cyan
        case .youtube: return Color(red: 1.0, green: 0.27, blue: 0.23)
        case .spotify: return Color(red: 0.12, green: 0.78, blue: 0.38)
        }
    }

    static func label(for source: AudioSource) -> String {
        switch source {
        case .local: return "iPhone"
        case .youtube: return "YouTube"
        case .spotify: return "Spotify"
        }
    }

    static func icon(for source: AudioSource) -> String {
        switch source {
        case .local: return "music.note"
        case .youtube: return "play.rectangle.fill"
        case .spotify: return "dot.radiowaves.left.and.right"
        }
    }

    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let t = Int(seconds.rounded(.down))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Estado de reproducción unificado de la fuente activa.
struct PlaybackInfo {
    let source: AudioSource
    let title: String
    let subtitle: String
    let artwork: UIImage?
    let isPlaying: Bool
    let elapsed: Double
    let duration: Double   // 0 = desconocida

    static func current(router: AudioRouter,
                        local: LocalPlayer,
                        youtube: YouTubeController,
                        spotify: SpotifyController) -> PlaybackInfo? {
        switch router.active {
        case .local:
            guard let t = local.current else { return nil }
            return PlaybackInfo(source: .local, title: t.title, subtitle: t.artist,
                                artwork: local.artwork, isPlaying: local.isPlaying,
                                elapsed: local.elapsed, duration: local.duration)
        case .youtube:
            guard !youtube.title.isEmpty else { return nil }
            let subtitle = youtube.adShowing ? "Saltando anuncio…" : (youtube.artist.isEmpty ? "YouTube" : youtube.artist)
            return PlaybackInfo(source: .youtube, title: youtube.title, subtitle: subtitle,
                                artwork: youtube.artwork, isPlaying: youtube.isPlaying,
                                elapsed: youtube.currentTime, duration: youtube.duration)
        case .spotify:
            guard !spotify.trackName.isEmpty else { return nil }
            return PlaybackInfo(source: .spotify, title: spotify.trackName, subtitle: spotify.artistName,
                                artwork: spotify.artwork, isPlaying: !spotify.isPaused,
                                elapsed: 0, duration: 0)
        }
    }
}
