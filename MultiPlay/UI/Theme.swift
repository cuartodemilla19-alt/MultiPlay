import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

enum Theme {
    static let indigo = Color(red: 0.31, green: 0.27, blue: 0.90)
    static let cyan = Color(red: 0.02, green: 0.71, blue: 0.83)
    static let accent = cyan

    /// Fondo negro (como los reproductores profesionales) y superficies algo más claras.
    static let background = Color(red: 0.071, green: 0.071, blue: 0.071)
    static let surface = Color(white: 0.11)
    static let elevated = Color(white: 0.17)
    static let secondaryText = Color(white: 0.70)
    static let card = Color.white.opacity(0.07)

    static let gradient = LinearGradient(colors: [indigo, cyan], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let likedGradient = LinearGradient(colors: [Color(red: 0.29, green: 0.16, blue: 0.86),
                                                       Color(red: 0.56, green: 0.80, blue: 0.93)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing)
    static let recentGradient = LinearGradient(colors: [Color(red: 0.06, green: 0.45, blue: 0.38),
                                                        Color(red: 0.36, green: 0.85, blue: 0.62)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
    static let deviceGradient = LinearGradient(colors: [Color(red: 0.85, green: 0.20, blue: 0.35),
                                                        Color(red: 0.98, green: 0.55, blue: 0.40)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
    static let importedGradient = LinearGradient(colors: [Color(red: 0.20, green: 0.30, blue: 0.80),
                                                          Color(red: 0.40, green: 0.75, blue: 0.98)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing)
    static let spotifyGradient = LinearGradient(colors: [Color(red: 0.05, green: 0.45, blue: 0.22),
                                                         Color(red: 0.12, green: 0.78, blue: 0.38)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing)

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

    static func greeting(now: Date = Date()) -> String {
        let hour = Calendar.current.component(.hour, from: now)
        switch hour {
        case 6..<12: return "Buenos días"
        case 12..<20: return "Buenas tardes"
        default: return "Buenas noches"
        }
    }

    static func songs(_ n: Int) -> String { n == 1 ? "1 canción" : "\(n) canciones" }

    // MARK: Géneros para explorar (se buscan en YouTube Music)

    struct Genre: Identifiable {
        let title: String
        let query: String
        let color: Color
        let symbol: String
        var id: String { title }
    }

    static let genres: [Genre] = [
        Genre(title: "Éxitos del momento", query: "éxitos del momento", color: Color(red: 0.86, green: 0.16, blue: 0.33), symbol: "flame.fill"),
        Genre(title: "Reguetón", query: "reguetón éxitos", color: Color(red: 0.55, green: 0.25, blue: 0.85), symbol: "speaker.wave.3.fill"),
        Genre(title: "Pop", query: "pop hits", color: Color(red: 0.15, green: 0.50, blue: 0.90), symbol: "star.fill"),
        Genre(title: "Rock", query: "rock clásico", color: Color(red: 0.55, green: 0.10, blue: 0.10), symbol: "guitars.fill"),
        Genre(title: "Hip hop", query: "hip hop", color: Color(red: 0.75, green: 0.45, blue: 0.10), symbol: "music.mic"),
        Genre(title: "Electrónica", query: "música electrónica", color: Color(red: 0.05, green: 0.55, blue: 0.60), symbol: "waveform"),
        Genre(title: "Latina", query: "música latina", color: Color(red: 0.90, green: 0.35, blue: 0.15), symbol: "sun.max.fill"),
        Genre(title: "Salsa y bachata", query: "salsa bachata", color: Color(red: 0.80, green: 0.15, blue: 0.55), symbol: "figure.dance"),
        Genre(title: "Indie", query: "indie", color: Color(red: 0.35, green: 0.55, blue: 0.20), symbol: "leaf.fill"),
        Genre(title: "Clásica", query: "música clásica", color: Color(red: 0.45, green: 0.38, blue: 0.30), symbol: "pianokeys"),
        Genre(title: "Lo-fi", query: "lofi para estudiar", color: Color(red: 0.30, green: 0.30, blue: 0.65), symbol: "headphones"),
        Genre(title: "Para entrenar", query: "música para entrenar", color: Color(red: 0.85, green: 0.55, blue: 0.05), symbol: "figure.run"),
        Genre(title: "Relax", query: "música relajante", color: Color(red: 0.20, green: 0.45, blue: 0.55), symbol: "moon.stars.fill"),
        Genre(title: "Años 80", query: "éxitos de los 80", color: Color(red: 0.75, green: 0.20, blue: 0.70), symbol: "radio.fill"),
        Genre(title: "Años 90", query: "éxitos de los 90", color: Color(red: 0.20, green: 0.40, blue: 0.75), symbol: "opticaldisc"),
        Genre(title: "Baladas", query: "baladas románticas", color: Color(red: 0.80, green: 0.25, blue: 0.30), symbol: "heart.fill")
    ]
}

/// Color de fondo sacado de la carátula, oscurecido para que el texto blanco se lea bien.
enum ArtworkPalette {
    private static let cache = NSCache<UIImage, UIColor>()
    private static let context = CIContext(options: [.workingColorSpace: NSNull()])

    static func color(for image: UIImage?) -> Color {
        guard let image else { return Theme.elevated }
        if let cached = cache.object(forKey: image) { return Color(cached) }
        let color = compute(image) ?? UIColor(white: 0.17, alpha: 1)
        cache.setObject(color, forKey: image)
        return Color(color)
    }

    private static func compute(_ image: UIImage) -> UIColor? {
        guard let input = CIImage(image: image) else { return nil }
        let filter = CIFilter.areaAverage()
        filter.inputImage = input
        filter.extent = input.extent
        guard let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &pixel, rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: nil)
        let average = UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                              blue: CGFloat(pixel[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        average.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: min(s * 1.25, 0.85), brightness: min(max(b, 0.30), 0.45), alpha: 1)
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
    let duration: Double        // 0 = desconocida
    /// "Reproduciendo desde…"
    let context: String
    /// Canción de YouTube actual (para "Me gusta").
    let youtubeSong: YouTubeSong?
    /// Aviso temporal: cargando, saltando anuncio o error.
    let notice: String?
    let isError: Bool

    static func current(router: AudioRouter,
                        local: LocalPlayer,
                        youtube: YouTubeController,
                        spotify: SpotifyController) -> PlaybackInfo? {
        switch router.active {
        case .local:
            guard let t = local.current else { return nil }
            return PlaybackInfo(source: .local, title: t.title, subtitle: t.artist,
                                artwork: local.artwork, isPlaying: local.isPlaying,
                                elapsed: local.elapsed, duration: local.duration,
                                context: local.queueTitle.isEmpty ? "Tu biblioteca" : local.queueTitle,
                                youtubeSong: nil, notice: nil, isError: false)
        case .youtube:
            guard !youtube.title.isEmpty else { return nil }
            var notice: String?
            if let error = youtube.playbackError {
                notice = error
            } else if youtube.isBuffering && !youtube.isPlaying {
                notice = "Cargando…"
            } else if youtube.adShowing {
                notice = "Saltando anuncio…"
            }
            return PlaybackInfo(source: .youtube, title: youtube.title,
                                subtitle: youtube.artist.isEmpty ? "YouTube" : youtube.artist,
                                artwork: youtube.artwork, isPlaying: youtube.isPlaying,
                                elapsed: youtube.currentTime, duration: youtube.duration,
                                context: youtube.queueTitle.isEmpty ? "YouTube" : youtube.queueTitle,
                                youtubeSong: youtube.current, notice: notice,
                                isError: youtube.playbackError != nil)
        case .spotify:
            guard !spotify.trackName.isEmpty else { return nil }
            return PlaybackInfo(source: .spotify, title: spotify.trackName, subtitle: spotify.artistName,
                                artwork: spotify.artwork, isPlaying: !spotify.isPaused,
                                elapsed: 0, duration: 0, context: "Spotify",
                                youtubeSong: nil, notice: nil, isError: false)
        }
    }
}
