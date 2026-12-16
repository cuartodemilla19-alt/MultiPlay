import AVFoundation
import MediaPlayer
import UIKit

enum AudioSource: String {
    case local, youtube, spotify
}

enum RepeatMode: String {
    case off, all, one
}

/// Decide qué fuente está activa, pausa las demás y recibe los comandos
/// remotos (pantalla de bloqueo, auriculares, volante y botones de CarPlay).
final class AudioRouter: ObservableObject {
    static let shared = AudioRouter()

    @Published private(set) var active: AudioSource = .local
    /// Orden aleatorio y repetición (afectan a la biblioteca y a la cola de YouTube).
    @Published var shuffle = false
    @Published var repeatMode: RepeatMode = .off

    private init() {}

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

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

    /// Activa una fuente y pausa las otras.
    func activate(_ source: AudioSource) {
        guard source != active else { return }
        active = source   // primero, para que las otras no publiquen "Now Playing" al pausarse
        if source != .local { LocalPlayer.shared.pause() }
        if source != .youtube { YouTubeController.shared.pause() }
        if source != .spotify { SpotifyController.shared.pause() }
        // La sesión de audio activa es lo que permite seguir sonando con la pantalla bloqueada.
        if source != .spotify { try? AVAudioSession.sharedInstance().setActive(true) }
    }

    var isPlaying: Bool {
        switch active {
        case .local: return LocalPlayer.shared.isPlaying
        case .youtube: return YouTubeController.shared.isPlaying
        case .spotify: return !SpotifyController.shared.isPaused
        }
    }

    func play() {
        switch active {
        case .local: LocalPlayer.shared.resume()
        case .youtube: YouTubeController.shared.play()
        case .spotify: SpotifyController.shared.resume()
        }
    }

    func pause() {
        switch active {
        case .local: LocalPlayer.shared.pause()
        case .youtube: YouTubeController.shared.pause()
        case .spotify: SpotifyController.shared.pause()
        }
    }

    func togglePlayPause() { isPlaying ? pause() : play() }

    func next() {
        switch active {
        case .local: LocalPlayer.shared.next()
        case .youtube: YouTubeController.shared.next()
        case .spotify: SpotifyController.shared.next()
        }
    }

    func previous() {
        switch active {
        case .local: LocalPlayer.shared.previous()
        case .youtube: YouTubeController.shared.previous()
        case .spotify: SpotifyController.shared.previous()
        }
    }

    func seek(to seconds: Double) {
        switch active {
        case .local: LocalPlayer.shared.seek(to: seconds)
        case .youtube: YouTubeController.shared.seek(to: seconds)
        case .spotify: SpotifyController.shared.seek(to: seconds)
        }
    }

    // MARK: - Comandos remotos

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.togglePlayPause(); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.previous(); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: e.positionTime)
            return .success
        }
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        DispatchQueue.main.async {
            switch type {
            case .began:
                if self.active == .local { LocalPlayer.shared.pause() }
            case .ended:
                let opts = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                if opts.contains(.shouldResume) { self.play() }
            @unknown default:
                break
            }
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
                        artwork: UIImage?) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
        if let artist, !artist.isEmpty { info[MPMediaItemPropertyArtist] = artist }
        if let album, !album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = album }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
