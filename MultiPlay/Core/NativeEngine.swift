import AVFoundation
import MediaPlayer
import UIKit

/// Motor nativo (AVPlayer, con ecualizador): música del iPhone sin DRM, archivos importados,
/// emisoras de radio y enlaces directos. Las canciones protegidas de Apple Music
/// se reproducen con el reproductor del sistema (sin ecualizador).
final class NativeEngine: NSObject {
    static let shared = NativeEngine()

    private let player = AVPlayer()
    private lazy var system: MPMusicPlayerController = {
        let p = MPMusicPlayerController.applicationQueuePlayer
        p.beginGeneratingPlaybackNotifications()
        NotificationCenter.default.addObserver(self, selector: #selector(systemStateChanged),
                                               name: .MPMusicPlayerControllerPlaybackStateDidChange, object: p)
        return p
    }()

    /// Id del MediaItem cargado.
    private(set) var loadedID: String?
    private(set) var usingSystem = false
    private var isLive = false
    private var wantsPlay = false
    private var systemStartedAt = Date.distantPast
    private var systemTimer: Timer?
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var itemObservation: NSKeyValueObservation?
    private var preloaded: (id: String, item: AVPlayerItem)?

    private override init() {
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(itemFinished(_:)), name: .AVPlayerItemDidPlayToEndTime, object: nil)
        nc.addObserver(self, selector: #selector(itemFailed(_:)), name: .AVPlayerItemFailedToPlayToEndTime, object: nil)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                                                      queue: .main) { [weak self] _ in self?.reportTime() }
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.reportStatus() }
        }
    }

    // MARK: - Carga

    func load(_ item: MediaItem, autoplay: Bool, startAt: Double) {
        stopSystemIfNeeded()
        loadedID = item.id
        wantsPlay = autoplay
        isLive = item.isLive

        switch item.kind {
        case .local:
            guard let track = item.track else {
                fail("Esta canción ya no está en el iPhone.")
                return
            }
            if let url = track.playableURL {
                startAV(url: url, id: item.id, startAt: startAt)
            } else if let media = track.mediaItem {
                startSystem(media, startAt: startAt)
            } else {
                fail("Esta canción no está descargada en el iPhone.")
            }
        case .radio, .url:
            guard let url = URL(string: item.ref), url.scheme?.hasPrefix("http") == true else {
                fail("El enlace no es válido.")
                return
            }
            startAV(url: url, id: item.id, startAt: item.isLive ? 0 : startAt)
        case .youtube, .soundcloud:
            break
        }
    }

    /// Prepara la siguiente canción para que empiece sin espera.
    func preload(_ item: MediaItem) {
        guard preloaded?.id != item.id else { return }
        var url: URL?
        switch item.kind {
        case .local: url = item.track?.playableURL
        case .url: url = URL(string: item.ref)
        default: url = nil
        }
        guard let url else { return }
        let avItem = makeItem(url)
        preloaded = (item.id, avItem)
        let asset = avItem.asset
        Task { _ = try? await asset.load(.isPlayable, .duration) }
    }

    private func makeItem(_ url: URL) -> AVPlayerItem {
        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = .spectral
        EQTap.attach(to: item)
        return item
    }

    private func startAV(url: URL, id: String, startAt: Double) {
        let avItem: AVPlayerItem
        if let p = preloaded, p.id == id {
            avItem = p.item
        } else {
            avItem = makeItem(url)
        }
        preloaded = nil
        if isLive { avItem.preferredForwardBufferDuration = 6 }
        itemObservation = avItem.observe(\.status, options: [.new]) { [weak self] it, _ in
            guard it.status == .failed else { return }
            let message = it.error?.localizedDescription ?? "No se pudo reproducir."
            DispatchQueue.main.async { self?.fail(message) }
        }
        player.replaceCurrentItem(with: avItem)
        applyRate()
        if startAt > 1 { player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600)) }
        if wantsPlay { player.play() }
    }

    private func startSystem(_ media: MPMediaItem, startAt: Double) {
        player.replaceCurrentItem(with: nil)
        usingSystem = true
        systemStartedAt = Date()
        system.setQueue(with: MPMediaItemCollection(items: [media]))
        if startAt > 1 { system.currentPlaybackTime = startAt }
        if wantsPlay { system.play() }
        systemTimer?.invalidate()
        systemTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.systemTick() }
    }

    private func stopSystemIfNeeded() {
        guard usingSystem else { return }
        usingSystem = false
        system.stop()
        systemTimer?.invalidate()
        systemTimer = nil
    }

    // MARK: - Controles

    func play() {
        wantsPlay = true
        if usingSystem {
            systemStartedAt = Date()
            system.play()
        } else {
            try? AVAudioSession.sharedInstance().setActive(true)
            applyRate()
            player.play()
        }
    }

    func pause() {
        wantsPlay = false
        player.pause()
        if usingSystem { system.pause() }
    }

    func stop() {
        guard loadedID != nil else { return }
        wantsPlay = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        itemObservation = nil
        stopSystemIfNeeded()
        loadedID = nil
    }

    func seek(to seconds: Double) {
        guard !isLive else { return }
        if usingSystem {
            system.currentPlaybackTime = seconds
        } else {
            player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        }
    }

    /// Velocidad (sin cambiar el tono). Las emisoras en directo van siempre a 1×.
    func applyRate() {
        let rate = isLive ? 1 : AudioEffects.shared.speed
        player.defaultRate = rate
        if player.timeControlStatus != .paused { player.rate = rate }
    }

    // MARK: - Estado hacia el Player

    private func reportTime() {
        guard let id = loadedID, !usingSystem else { return }
        let t = player.currentTime().seconds
        let d = player.currentItem?.duration.seconds ?? 0
        Player.shared.backendTime(.native, id: id, elapsed: t.isFinite ? t : 0, duration: d.isFinite ? d : 0)
    }

    private func reportStatus() {
        guard let id = loadedID, !usingSystem else { return }
        switch player.timeControlStatus {
        case .playing:
            Player.shared.backendState(.native, id: id, playing: true, buffering: false)
        case .waitingToPlayAtSpecifiedRate:
            Player.shared.backendState(.native, id: id, playing: false, buffering: true)
        case .paused:
            Player.shared.backendState(.native, id: id, playing: false, buffering: false)
            healUnexpectedPause(id)
        @unknown default:
            break
        }
    }

    /// Si de verdad sale sonido (no solo que el usuario quiera que suene).
    var isAudible: Bool {
        usingSystem ? system.playbackState == .playing : player.rate > 0
    }

    /// iOS paró la canción sin que nadie la pausara (p. ej. al salir de la app) y no hay una
    /// interrupción real (llamada, Siri…): se reanuda al momento en vez de dejar un silencio.
    private func healUnexpectedPause(_ id: String) {
        guard wantsPlay, !isLive else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.wantsPlay, self.loadedID == id, !self.usingSystem,
                  self.player.timeControlStatus == .paused,
                  Player.shared.current?.id == id,
                  let item = self.player.currentItem, item.status == .readyToPlay,
                  !AudioRouter.shared.interruptionInProgress,
                  AudioRouter.shared.active == .player else { return }
            let left = item.duration.seconds - item.currentTime().seconds
            if left.isFinite && left < 0.6 { return }   // terminó: la siguiente la pone el reproductor
            DiagLog.shared.add("La canción del iPhone se paró sola: se reanuda")
            try? AVAudioSession.sharedInstance().setActive(true)
            self.applyRate()
            self.player.play()
        }
    }

    private func fail(_ message: String) {
        guard let id = loadedID else { return }
        Player.shared.backendFailed(.native, id: id, message: message)
    }

    @objc private func itemFinished(_ note: Notification) {
        guard let item = note.object as? AVPlayerItem else { return }
        DispatchQueue.main.async {
            guard item === self.player.currentItem, let id = self.loadedID else { return }
            Player.shared.backendFinished(.native, id: id)
        }
    }

    @objc private func itemFailed(_ note: Notification) {
        guard let item = note.object as? AVPlayerItem else { return }
        DispatchQueue.main.async {
            guard item === self.player.currentItem else { return }
            self.fail(self.isLive ? "Se perdió la conexión con la emisora." : "La reproducción se interrumpió.")
        }
    }

    private func systemTick() {
        guard usingSystem, let id = loadedID else { return }
        let t = system.currentPlaybackTime
        let d = system.nowPlayingItem?.playbackDuration ?? 0
        Player.shared.backendTime(.native, id: id, elapsed: t.isFinite ? t : 0, duration: d)
    }

    @objc private func systemStateChanged() {
        DispatchQueue.main.async {
            guard self.usingSystem, let id = self.loadedID,
                  Date().timeIntervalSince(self.systemStartedAt) > 1.5 else { return }
            switch self.system.playbackState {
            case .playing:
                Player.shared.backendState(.native, id: id, playing: true, buffering: false)
            case .stopped:
                if self.wantsPlay { Player.shared.backendFinished(.native, id: id) }
            case .paused:
                if self.wantsPlay && self.system.nowPlayingItem == nil {
                    Player.shared.backendFinished(.native, id: id)
                } else {
                    Player.shared.backendState(.native, id: id, playing: false, buffering: false)
                }
            default:
                break
            }
        }
    }
}
