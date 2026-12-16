import AVFoundation

/// Cuando suena YouTube, el audio lo produce WebKit en otro proceso y iOS puede tomar
/// los controles de la pantalla bloqueada de la página (solo play/pausa). Mientras tanto
/// la app reproduce silencio para seguir siendo ella "lo que suena" y que la pantalla
/// bloqueada use sus controles (barra, siguiente, anterior, me gusta).
final class NowPlayingAnchor {
    static let shared = NowPlayingAnchor()

    /// Opción "Controles completos con YouTube" de Ajustes.
    static let defaultsKey = "lockScreenAnchor"
    static var enabledByDefault: Bool { UserDefaults.standard.bool(forKey: defaultsKey) }
    var forceEnabled = false
    var isEnabled: Bool { forceEnabled || Self.enabledByDefault }

    private var player: AVAudioPlayer?
    private(set) var isActive = false

    private init() {}

    /// Aplica la opción de Ajustes a lo que suena ahora.
    func refresh() {
        let router = AudioRouter.shared
        let web = router.active == .browser || (router.active == .player && Player.shared.current?.kind == .youtube)
        setActive(router.isPlaying && web)
    }

    func setActive(_ on: Bool) {
        let want = on && isEnabled
        guard want != isActive else { return }
        isActive = want
        if want {
            if player == nil {
                player = try? AVAudioPlayer(data: Self.silence)
                player?.numberOfLoops = -1
                player?.volume = 0
                player?.prepareToPlay()
            }
            player?.play()
        } else {
            player?.pause()
        }
    }

    /// Un segundo de silencio (WAV 16 bits, 8 kHz).
    private static let silence: Data = {
        let rate = 8000
        var data = Data()
        func append<T>(_ v: T) { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + rate * 2).littleEndian)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16).littleEndian)
        append(UInt16(1).littleEndian); append(UInt16(1).littleEndian)
        append(UInt32(rate).littleEndian); append(UInt32(rate * 2).littleEndian)
        append(UInt16(2).littleEndian); append(UInt16(16).littleEndian)
        data.append(contentsOf: Array("data".utf8)); append(UInt32(rate * 2).littleEndian)
        data.append(Data(count: rate * 2))
        return data
    }()
}
