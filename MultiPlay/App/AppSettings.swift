import Foundation

/// Ajustes de la app (pestaña Ajustes). Se guardan en el iPhone.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    enum YouTubeQuality: String, CaseIterable, Identifiable {
        case datos, auto, alta
        var id: String { rawValue }
        var title: String {
            switch self {
            case .datos: return "Ahorro de datos"
            case .auto: return "Automática"
            case .alta: return "Alta"
            }
        }
        var detail: String {
            switch self {
            case .datos: return "Pide la versión más ligera. Gasta menos datos y arranca antes."
            case .auto: return "Se elige según tu conexión."
            case .alta: return "Pide la mejor versión disponible. Gasta más datos."
            }
        }
    }

    /// Aspecto del reproductor a pantalla completa.
    enum PlayerStyle: String, CaseIterable, Identifiable {
        case modern, cassette, cd, minimal
        var id: String { rawValue }
        var title: String {
            switch self {
            case .modern: return "Moderno"
            case .cassette: return "Casete retro"
            case .cd: return "Reproductor de CD"
            case .minimal: return "Minimalista"
            }
        }
        var icon: String {
            switch self {
            case .modern: return "rectangle.portrait"
            case .cassette: return "recordingtape"
            case .cd: return "opticaldisc"
            case .minimal: return "circle"
            }
        }
        /// Se abre a pantalla completa (las retro y la minimalista); la moderna, como hoja.
        var isFullScreen: Bool { self != .modern }
    }

    /// Acabado del reproductor de casete.
    enum CassetteFinish: String, CaseIterable, Identifiable {
        case silver, graphite, blue, red, pink
        case oledRed, oledNeon, oledGreen, oledGold
        case sunset, mint, champagne
        var id: String { rawValue }
        var title: String {
            switch self {
            case .silver: return "Plata"
            case .graphite: return "Grafito"
            case .blue: return "Azul"
            case .red: return "Rojo"
            case .pink: return "Rosa"
            case .oledRed: return "Negro OLED · rojo"
            case .oledNeon: return "Negro OLED · neón"
            case .oledGreen: return "Negro OLED · verde"
            case .oledGold: return "Negro OLED · oro"
            case .sunset: return "Atardecer"
            case .mint: return "Menta"
            case .champagne: return "Champán"
            }
        }
        /// Carcasa negro puro, pensada para pantallas OLED.
        var isOLED: Bool { [.oledRed, .oledNeon, .oledGreen, .oledGold].contains(self) }
    }

    // Apariencia
    @Published var playerStyle: PlayerStyle { didSet { save(playerStyle.rawValue, "playerStyle") } }
    @Published var cassetteFinish: CassetteFinish { didSet { save(cassetteFinish.rawValue, "cassetteFinish") } }
    /// Vueltas por segundo del disco en el reproductor de CD (0 = quieto).
    @Published var discSpeed: Double { didSet { save(discSpeed, "discSpeed") } }
    static let discSpeedRange = 0.0...4.0
    static let defaultDiscSpeed = 1.4

    // Sonido
    /// Fundido entre canciones de tu música (0 = sin fundido).
    @Published var crossfade: Double { didSet { save(crossfade, "crossfade") } }
    /// Bajar y subir el volumen suavemente al pausar y reanudar.
    @Published var smoothPause: Bool { didSet { save(smoothPause, "smoothPause") } }

    // YouTube
    @Published var youtubeQuality: YouTubeQuality {
        didSet { save(youtubeQuality.rawValue, "youtubeQuality"); YouTubePlayer.shared.applySettings() }
    }
    /// Sin pista de vídeo: iOS no corta la música al salir de la app o bloquear el móvil.
    @Published var audioOnly: Bool { didSet { save(audioOnly, "audioOnly"); YouTubePlayer.shared.applySettings() } }
    /// Al acabarse la cola, seguir con canciones parecidas.
    @Published var autoRadio: Bool { didSet { save(autoRadio, "autoRadio") } }

    // Reproducción
    /// Al abrir la app, recuperar lo que sonaba (en pausa, en el mismo punto).
    @Published var resumeOnLaunch: Bool { didSet { save(resumeOnLaunch, "resumeOnLaunch") } }
    /// Pausar al desconectar auriculares o el coche (si no, sigue por el altavoz).
    @Published var pauseOnDisconnect: Bool { didSet { save(pauseOnDisconnect, "pauseOnDisconnect") } }

    // Conducción
    /// Abrir el modo conducción al conectar el iPhone al coche (CarPlay).
    @Published var drivingAutoOpen: Bool { didSet { save(drivingAutoOpen, "drivingAutoOpen") } }
    /// En modo conducción la pantalla no se apaga.
    @Published var drivingKeepAwake: Bool {
        didSet { save(drivingKeepAwake, "drivingKeepAwake"); DrivingMode.shared.applyIdleTimer() }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: "set." + key) as? Bool ?? fallback }
        crossfade = min(max(defaults.object(forKey: "set.crossfade") as? Double ?? 0, 0), 12)
        smoothPause = bool("smoothPause", true)
        youtubeQuality = YouTubeQuality(rawValue: defaults.string(forKey: "set.youtubeQuality") ?? "") ?? .datos
        audioOnly = bool("audioOnly", true)
        autoRadio = bool("autoRadio", true)
        resumeOnLaunch = bool("resumeOnLaunch", true)
        pauseOnDisconnect = bool("pauseOnDisconnect", true)
        drivingAutoOpen = bool("drivingAutoOpen", false)
        drivingKeepAwake = bool("drivingKeepAwake", true)
        playerStyle = PlayerStyle(rawValue: defaults.string(forKey: "set.playerStyle") ?? "") ?? .modern
        cassetteFinish = CassetteFinish(rawValue: defaults.string(forKey: "set.cassetteFinish") ?? "") ?? .silver
        discSpeed = min(max(defaults.object(forKey: "set.discSpeed") as? Double ?? Self.defaultDiscSpeed,
                            Self.discSpeedRange.lowerBound), Self.discSpeedRange.upperBound)
    }

    private func save(_ value: Any, _ key: String) { defaults.set(value, forKey: "set." + key) }
}
