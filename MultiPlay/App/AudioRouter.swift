import AVFoundation
import MediaPlayer
import UIKit

/// Quién controla el audio ahora mismo.
enum PlaybackEngine {
    /// El reproductor de MultiPlay (cola con iPhone, YouTube, SoundCloud, radio…).
    case player
    /// Un vídeo que el usuario abrió en la pestaña YouTube (navegador).
    case browser
    /// La app de Spotify, controlada a distancia.
    case spotify
}

/// Decide qué motor está activo, pausa los demás y recibe los comandos remotos
/// (pantalla de bloqueo, auriculares, volante y botones de CarPlay).
final class AudioRouter: ObservableObject {
    static let shared = AudioRouter()

    @Published private(set) var active: PlaybackEngine = .player
    private var resumeAfterInterruption = false

    private init() {}

    func configure() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            print("AudioSession error:", error)
        }
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(handleInterruption(_:)),
                                               name: AVAudioSession.interruptionNotification,
                                               object: session)
        setupRemoteCommands()
        UIApplication.shared.beginReceivingRemoteControlEvents()
    }

    func activate(_ engine: PlaybackEngine) {
        if engine != .spotify { try? AVAudioSession.sharedInstance().setActive(true) }
        guard engine != active else { return }
        active = engine   // primero, para que los demás no publiquen "Ahora suena" al pausarse
        DispatchQueue.main.async { YouTubeController.shared.scheduleQueueSync() }
        switch engine {
        case .player:
            YouTubeController.shared.pauseBrowserVideo()
            SpotifyController.shared.pause()
        case .browser:
            Player.shared.suspendForBrowser()
            SpotifyController.shared.pause()
        case .spotify:
            Player.shared.pause()
            NowPlayingAnchor.shared.setActive(false)
            YouTubeController.shared.pauseBrowserVideo()
        }
    }

    var isPlaying: Bool {
        switch active {
        case .player: return Player.shared.isPlaying
        case .browser: return YouTubeController.shared.isPlaying
        case .spotify: return !SpotifyController.shared.isPaused
        }
    }

    func play() {
        switch active {
        case .player: Player.shared.resume()
        case .browser: YouTubeController.shared.browserPlay()
        case .spotify: SpotifyController.shared.resume()
        }
    }

    func pause() {
        switch active {
        case .player: Player.shared.pause()
        case .browser: YouTubeController.shared.browserPause()
        case .spotify: SpotifyController.shared.pause()
        }
    }

    func togglePlayPause() { isPlaying ? pause() : play() }

    func next() {
        switch active {
        case .player: Player.shared.next()
        case .browser: YouTubeController.shared.browserNext()
        case .spotify: SpotifyController.shared.next()
        }
    }

    func previous() {
        switch active {
        case .player: Player.shared.previous()
        case .browser: YouTubeController.shared.browserPrevious()
        case .spotify: SpotifyController.shared.previous()
        }
    }

    func seek(to seconds: Double) {
        switch active {
        case .player: Player.shared.seek(to: seconds)
        case .browser: YouTubeController.shared.browserSeek(to: seconds)
        case .spotify: SpotifyController.shared.seek(to: seconds)
        }
    }

    // MARK: - Comandos remotos

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.logCommand("play"); self?.play(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.logCommand("pause"); self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.logCommand("play/pausa"); self?.togglePlayPause(); return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.logCommand("siguiente"); self?.next(); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in
            self?.logCommand("anterior"); self?.previous(); return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.logCommand(String(format: "barra a %.0f s", e.positionTime))
            self?.seek(to: e.positionTime)
            return .success
        }
        // Siguiente/Anterior siempre visibles: si hubiera botones de ±15 s, iOS los pondría
        // en su lugar en la pantalla bloqueada y en CarPlay.
        for command in [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand,
                        c.nextTrackCommand, c.previousTrackCommand, c.changePlaybackPositionCommand] {
            command.isEnabled = true
        }
        for command in [c.skipForwardCommand, c.skipBackwardCommand,
                        c.seekForwardCommand, c.seekBackwardCommand] as [MPRemoteCommand] {
            command.isEnabled = false
        }
        // "Me gusta" (CarPlay y, si iOS lo muestra, la pantalla bloqueada).
        c.likeCommand.localizedTitle = "Me gusta"
        c.likeCommand.localizedShortTitle = "Me gusta"
        c.likeCommand.addTarget { [weak self] _ in
            guard let item = self?.currentItem else { return .noActionableNowPlayingItem }
            UserLibrary.shared.toggleLike(item)
            self?.refreshFeedback()
            return .success
        }
        c.likeCommand.isEnabled = feedbackCommandsEnabled
    }

    /// Órdenes que iOS entrega a la app (pantalla bloqueada con "Controles completos", CarPlay,
    /// auriculares…). Con YouTube la página tiene que trabajar unos segundos: se mantiene despierta.
    private func logCommand(_ name: String) {
        DiagLog.shared.add("Botón del sistema (app): \(name) · motor \(active)")
        if active == .browser || (active == .player && Player.shared.current?.kind.backend == .youtube) {
            YouTubeController.shared.keepAwake(for: 20)
        }
    }

    /// Los botones de valoración pueden ocupar el sitio de Anterior en la pantalla bloqueada:
    /// solo se activan si las pruebas demuestran que no lo tapan.
    static var feedbackEnabledByDefault = false
    private lazy var feedbackCommandsEnabled = Self.feedbackEnabledByDefault

    func setFeedbackCommandsEnabled(_ on: Bool) {
        feedbackCommandsEnabled = on
        MPRemoteCommandCenter.shared().likeCommand.isEnabled = on
        refreshFeedback()
    }

    /// Lo que suena ahora, sea cual sea el motor (para "Me gusta").
    var currentItem: MediaItem? {
        switch active {
        case .player: return Player.shared.current
        case .browser: return YouTubeController.shared.browserItem
        case .spotify: return nil
        }
    }

    /// Marca "Me gusta" según la canción actual (pantalla bloqueada y CarPlay).
    func refreshFeedback() {
        let liked = currentItem.map { UserLibrary.shared.isLiked($0) } ?? false
        MPRemoteCommandCenter.shared().likeCommand.isActive = liked
        NotificationCenter.default.post(name: .nowPlayingLikeChanged, object: nil)
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let wasSuspended = (info[AVAudioSessionInterruptionWasSuspendedKey] as? Bool) == true
        DispatchQueue.main.async {
            switch type {
            case .began:
                // Aviso atrasado de cuando la app estuvo suspendida: no interrumpe nada ahora.
                if wasSuspended {
                    DiagLog.shared.add("Aviso de interrupción antiguo (app suspendida): se ignora")
                    return
                }
                // Se recuerda si sonaba: al terminar solo se reanuda lo que el usuario no había pausado.
                self.resumeAfterInterruption = self.wantsToPlay
                self.interruptionToken += 1
                let token = self.interruptionToken
                YouTubeController.shared.setInterrupted(true)
                DiagLog.shared.add("Interrupción del audio: empieza (sonaba: \(self.resumeAfterInterruption))")
                // Al salir de la app, iOS o la página web oculta pueden avisar de una "interrupción" que
                // en realidad no para nada. Antes se pausaba todo y había un silencio hasta el aviso de fin.
                // Ahora se mira un momento después: si sigue sonando, no era real y no se toca nada.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    guard self.interruptionToken == token, !self.interruptionEnded else { return }
                    if self.resumeAfterInterruption && self.isAudible {
                        self.interruptionEnded = true
                        DiagLog.shared.add("La interrupción no paró el sonido: se sigue sin cortes")
                        YouTubeController.shared.setInterrupted(false)
                        YouTubeController.shared.resumeIfStopped()
                        return
                    }
                    self.isInterrupted = true
                    if self.resumeAfterInterruption && self.active != .spotify { self.pause() }
                }
                self.interruptionEnded = false
            case .ended:
                self.interruptionEnded = true
                self.isInterrupted = false
                YouTubeController.shared.setInterrupted(false)
                let opts = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                let resume = self.resumeAfterInterruption
                self.resumeAfterInterruption = false
                DiagLog.shared.add("Interrupción del audio: termina (reanudar: \(resume && opts.contains(.shouldResume)))")
                if opts.contains(.shouldResume) && resume {
                    try? AVAudioSession.sharedInstance().setActive(true)
                    if self.isAudible {
                        YouTubeController.shared.resumeIfStopped()
                    } else {
                        self.play()
                    }
                }
            @unknown default:
                break
            }
        }
    }

    private var interruptionToken = 0
    private var interruptionEnded = true
    /// Una interrupción real (llamada, Siri, otra app) tiene el sonido parado.
    private(set) var isInterrupted = false
    /// Hay un aviso de interrupción sin resolver (aún no se sabe si es real).
    var interruptionInProgress: Bool { !interruptionEnded || isInterrupted }

    /// Si de verdad sale sonido ahora mismo (no lo que pidió el usuario).
    var isAudible: Bool {
        switch active {
        case .player:
            switch Player.shared.current?.kind.backend {
            case .native?: return NativeEngine.shared.isAudible
            case .youtube?: return YouTubeController.shared.pageIsPlaying
            case .soundcloud?: return SoundCloudPlayer.shared.isAudible
            case nil: return false
            }
        case .browser: return YouTubeController.shared.pageIsPlaying
        case .spotify: return false
        }
    }

    /// Si debería estar sonando: para el reproductor cuenta lo que pidió el usuario,
    /// aunque el sistema ya haya parado el sonido por la interrupción.
    private var wantsToPlay: Bool {
        switch active {
        case .player: return Player.shared.wantsToPlay || Player.shared.isPlaying
        case .browser, .spotify: return isPlaying
        }
    }
}

/// Publica la información de "Ahora suena" (pantalla de bloqueo y CarPlay).
enum NowPlaying {
    static func publish(title: String,
                        artist: String?,
                        album: String?,
                        duration: Double,
                        elapsed: Double,
                        isPlaying: Bool,
                        artwork: UIImage?,
                        isLive: Bool = false,
                        rate: Double = 1) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: rate,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: isLive
        ]
        if let artist, !artist.isEmpty { info[MPMediaItemPropertyArtist] = artist }
        if let album, !album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = album }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        // La barra de la pantalla bloqueada se puede arrastrar si la canción tiene duración
        // (las emisoras en directo no).
        let seekable = !isLive && duration > 0
        let position = MPRemoteCommandCenter.shared().changePlaybackPositionCommand
        if position.isEnabled != seekable { position.isEnabled = seekable }
    }
}

extension Notification.Name {
    /// Cambió el "Me gusta" de lo que suena (lo usa CarPlay para el corazón).
    static let nowPlayingLikeChanged = Notification.Name("nowPlayingLikeChanged")
}
