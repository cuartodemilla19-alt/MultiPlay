import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Diseño futurista y minimalista: negro profundo, cristal translúcido, bordes finos
/// y un acento cian → violeta que brilla con suavidad.
enum Theme {
    static let cyan = Color(red: 0.36, green: 0.92, blue: 1.0)
    static let violet = Color(red: 0.58, green: 0.47, blue: 1.0)
    static let indigo = Color(red: 0.30, green: 0.26, blue: 0.85)
    static let accent = cyan

    /// Fondos y superficies.
    static let background = Color(red: 0.027, green: 0.031, blue: 0.045)
    static let surface = Color.white.opacity(0.045)
    static let elevated = Color.white.opacity(0.08)
    static let card = Color.white.opacity(0.05)
    static let hairline = Color.white.opacity(0.10)
    static let secondaryText = Color.white.opacity(0.56)
    static let tertiaryText = Color.white.opacity(0.36)

    static let accentGradient = LinearGradient(colors: [cyan, violet], startPoint: .leading, endPoint: .trailing)
    static let gradient = LinearGradient(colors: [violet, cyan], startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Portadas de las listas fijas: tonos profundos de dos colores.
    static let likedGradient = tile(Color(red: 0.34, green: 0.22, blue: 0.95), Color(red: 0.36, green: 0.85, blue: 1.0))
    static let recentGradient = tile(Color(red: 0.02, green: 0.40, blue: 0.42), Color(red: 0.30, green: 0.95, blue: 0.78))
    static let deviceGradient = tile(Color(red: 0.60, green: 0.12, blue: 0.48), Color(red: 0.98, green: 0.42, blue: 0.55))
    static let importedGradient = tile(Color(red: 0.10, green: 0.22, blue: 0.70), Color(red: 0.36, green: 0.70, blue: 1.0))
    static let spotifyGradient = tile(Color(red: 0.03, green: 0.32, blue: 0.16), Color(red: 0.12, green: 0.84, blue: 0.40))
    static let playlistGradient = tile(Color(red: 0.24, green: 0.14, blue: 0.55), Color(red: 0.75, green: 0.36, blue: 0.95))
    static let radioGradient = tile(Color(red: 0.32, green: 0.16, blue: 0.80), Color(red: 0.24, green: 0.62, blue: 1.0))
    static let statsGradient = tile(Color(red: 0.75, green: 0.30, blue: 0.12), Color(red: 0.95, green: 0.25, blue: 0.48))
    static let hiddenGradient = tile(Color(white: 0.16), Color(white: 0.38))
    static let youtubeGradient = tile(Color(red: 0.55, green: 0.04, blue: 0.10), Color(red: 1.0, green: 0.30, blue: 0.36))

    static let spotifyGreen = Color(red: 0.12, green: 0.84, blue: 0.40)

    private static func tile(_ a: Color, _ b: Color) -> LinearGradient {
        LinearGradient(colors: [a, b], startPoint: .bottomLeading, endPoint: .topTrailing)
    }

    // MARK: Textos

    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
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
        Genre(title: "Éxitos del momento", query: "éxitos del momento", color: Color(red: 1.0, green: 0.24, blue: 0.42), symbol: "flame"),
        Genre(title: "Reguetón", query: "reguetón éxitos", color: Color(red: 0.66, green: 0.35, blue: 1.0), symbol: "speaker.wave.3"),
        Genre(title: "Pop", query: "pop hits", color: Color(red: 0.25, green: 0.60, blue: 1.0), symbol: "sparkles"),
        Genre(title: "Rock", query: "rock clásico", color: Color(red: 0.95, green: 0.25, blue: 0.20), symbol: "guitars"),
        Genre(title: "Hip hop", query: "hip hop", color: Color(red: 1.0, green: 0.62, blue: 0.18), symbol: "music.mic"),
        Genre(title: "Electrónica", query: "música electrónica", color: Color(red: 0.20, green: 0.92, blue: 0.95), symbol: "waveform"),
        Genre(title: "Latina", query: "música latina", color: Color(red: 1.0, green: 0.45, blue: 0.22), symbol: "sun.max"),
        Genre(title: "Salsa y bachata", query: "salsa bachata", color: Color(red: 0.95, green: 0.25, blue: 0.70), symbol: "figure.dance"),
        Genre(title: "Indie", query: "indie", color: Color(red: 0.45, green: 0.85, blue: 0.35), symbol: "leaf"),
        Genre(title: "Clásica", query: "música clásica", color: Color(red: 0.85, green: 0.72, blue: 0.48), symbol: "pianokeys"),
        Genre(title: "Lo-fi", query: "lofi para estudiar", color: Color(red: 0.48, green: 0.50, blue: 1.0), symbol: "headphones"),
        Genre(title: "Para entrenar", query: "música para entrenar", color: Color(red: 1.0, green: 0.78, blue: 0.10), symbol: "figure.run"),
        Genre(title: "Relax", query: "música relajante", color: Color(red: 0.30, green: 0.75, blue: 0.85), symbol: "moon.stars"),
        Genre(title: "Años 80", query: "éxitos de los 80", color: Color(red: 0.95, green: 0.30, blue: 0.90), symbol: "radio"),
        Genre(title: "Años 90", query: "éxitos de los 90", color: Color(red: 0.32, green: 0.55, blue: 1.0), symbol: "opticaldisc"),
        Genre(title: "Baladas", query: "baladas románticas", color: Color(red: 1.0, green: 0.35, blue: 0.45), symbol: "heart")
    ]
}

// MARK: - Piezas del diseño

extension View {
    /// Panel translúcido con borde fino.
    func panel(cornerRadius: CGFloat = 16) -> some View {
        background(Theme.surface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.6))
    }

    /// Cristal esmerilado (mini reproductor, avisos, selectores).
    func glass(cornerRadius: CGFloat = 16) -> some View {
        background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.6))
    }

    /// Fondo con luces suaves de colores (la "aurora" de la app).
    func auroraBackground(_ tint: Color? = nil) -> some View {
        background(AuroraBackground(tint: tint))
    }
}

/// Fondo negro profundo con dos halos de luz difuminados arriba.
struct AuroraBackground: View {
    var tint: Color? = nil

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .top) {
                Theme.background
                Circle()
                    .fill((tint ?? Theme.violet).opacity(0.30))
                    .frame(width: w * 1.1, height: w * 1.1)
                    .blur(radius: 110)
                    .offset(x: -w * 0.35, y: -w * 0.75)
                Circle()
                    .fill(Theme.cyan.opacity(0.16))
                    .frame(width: w * 0.9, height: w * 0.9)
                    .blur(radius: 110)
                    .offset(x: w * 0.45, y: -w * 0.55)
            }
            .frame(width: w, height: geo.size.height, alignment: .top)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Etiqueta pequeña en mayúsculas y monoespaciada, con aire técnico.
struct Eyebrow: View {
    let text: String
    var color: Color = Theme.tertiaryText

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .tracking(1.8)
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

/// Título grande de pantalla: etiqueta técnica encima y texto fino y amplio.
struct ScreenTitle: View {
    let eyebrow: String
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(Theme.accentGradient).frame(width: 5, height: 5)
                Eyebrow(text: eyebrow)
            }
            Text(title)
                .font(.system(size: 30, weight: .semibold))
                .tracking(-0.6)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }
}

/// Color de fondo sacado de la carátula, oscurecido para que el texto blanco se lea bien.
enum ArtworkPalette {
    private static let cache = NSCache<UIImage, UIColor>()
    private static let context = CIContext(options: [.workingColorSpace: NSNull()])

    static func color(for image: UIImage?) -> Color {
        guard let image else { return Theme.indigo.opacity(0.55) }
        if let cached = cache.object(forKey: image) { return Color(cached) }
        let color = compute(image) ?? UIColor(white: 0.12, alpha: 1)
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
        return UIColor(hue: h, saturation: min(s * 1.35, 0.9), brightness: min(max(b, 0.26), 0.42), alpha: 1)
    }
}

/// Lo que suena ahora, venga del reproductor, del navegador de YouTube o de Spotify.
struct PlaybackInfo {
    let engine: PlaybackEngine
    let title: String
    let subtitle: String
    let artwork: UIImage?
    let isPlaying: Bool
    /// "Reproduciendo desde…"
    let context: String
    /// Elemento del reproductor (para Me gusta, playlists, letra…).
    let item: MediaItem?
    /// Aviso temporal: cargando, saltando anuncio o error.
    let notice: String?
    let isError: Bool
    let icon: String
    let color: Color

    var isLive: Bool { item?.isLive ?? false }

    static func current(router: AudioRouter,
                        player: Player,
                        youtube: YouTubeController,
                        spotify: SpotifyController) -> PlaybackInfo? {
        switch router.active {
        case .player:
            guard let item = player.current else { return nil }
            var notice = player.notice
            if notice == nil && item.kind == .youtube && youtube.adShowing {
                notice = "Saltando anuncio…"
            } else if notice == nil && player.isBuffering && !player.isPlaying {
                notice = "Cargando…"
            }
            return PlaybackInfo(engine: .player, title: item.title,
                                subtitle: item.artist.isEmpty ? item.kind.label : item.artist,
                                artwork: player.artwork, isPlaying: player.isPlaying,
                                context: player.context.isEmpty ? item.kind.label : player.context,
                                item: item, notice: notice, isError: player.isError,
                                icon: item.kind.icon, color: item.kind.color)
        case .browser:
            guard !youtube.title.isEmpty else { return nil }
            return PlaybackInfo(engine: .browser, title: youtube.title,
                                subtitle: youtube.artist.isEmpty ? "YouTube" : youtube.artist,
                                artwork: youtube.artwork, isPlaying: youtube.isPlaying,
                                context: "Navegador de YouTube", item: youtube.browserItem,
                                notice: youtube.adShowing ? "Saltando anuncio…" : nil, isError: false,
                                icon: "play.rectangle.fill", color: MediaItem.Kind.youtube.color)
        case .spotify:
            guard !spotify.trackName.isEmpty else { return nil }
            return PlaybackInfo(engine: .spotify, title: spotify.trackName, subtitle: spotify.artistName,
                                artwork: spotify.artwork, isPlaying: !spotify.isPaused,
                                context: "Spotify", item: nil, notice: nil, isError: false,
                                icon: "dot.radiowaves.left.and.right", color: Theme.spotifyGreen)
        }
    }
}
