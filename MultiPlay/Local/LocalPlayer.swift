import AVFoundation
import MediaPlayer
import UIKit

enum RepeatMode: Int {
    case off, all, one
}

/// Reproductor de la música guardada. Sigue sonando con la pantalla bloqueada y se controla
/// desde la pantalla bloqueada, el Centro de control, los auriculares y el coche.
/// Fundido entre canciones (dos reproductores que se cruzan) y fundidos suaves al pausar.
final class LocalPlayer: NSObject, ObservableObject {
    static let shared = LocalPlayer()

    @Published private(set) var queue: [Song] = []
    @Published private(set) var index = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var shuffle = false
    @Published var repeatMode: RepeatMode = .off

    var current: Song? { queue.indices.contains(index) ? queue[index] : nil }

    /// El reproductor que suena (durante un fundido, el de la canción que entra).
    private(set) var player = AVPlayer()
    /// Temporizador «al acabar la canción».
    var stopAfterCurrent = false

    private var original: [Song] = []
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var controlObservation: NSKeyValueObservation?
    private var resumeAfterInterruption = false
    /// La pantalla bloqueada muestra esta música (si no, la de YouTube).
    private(set) var ownsNowPlaying = false

    // Fundidos
    private let ramp = VolumeRamp()
    private let crossRamp = VolumeRamp()
    private var outgoing: AVPlayer?
    private(set) var isCrossfading = false
    private var pendingPause = false

    private override init() {
        super.init()
        attach(player)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(itemEnded(_:)), name: .AVPlayerItemDidPlayToEndTime, object: nil)
        center.addObserver(self, selector: #selector(interruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(routeChanged(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(leavingApp), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(leavingApp), name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    /// Engancha el tiempo y el estado de un reproductor (al cruzar canciones cambia de reproductor).
    private func attach(_ p: AVPlayer) {
        timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
                                                 queue: .main) { [weak self] time in
            guard let self else { return }
            let t = CMTimeGetSeconds(time)
            if t.isFinite, abs(t - self.elapsed) > 0.2 { self.elapsed = t }
            if let d = self.player.currentItem?.duration, d.isNumeric {
                let seconds = CMTimeGetSeconds(d)
                if seconds.isFinite, seconds > 0, abs(seconds - self.duration) > 0.5 { self.duration = seconds }
            }
            self.checkCrossfade()
        }
        controlObservation = p.observe(\.timeControlStatus, options: [.new]) { [weak self] observed, _ in
            DispatchQueue.main.async {
                guard let self, observed === self.player else { return }
                let playing = observed.timeControlStatus != .paused
                if playing != self.isPlaying {
                    self.isPlaying = playing
                    self.updateNowPlaying()
                }
            }
        }
    }

    private func detach(_ p: AVPlayer) {
        if let timeObserver { p.removeTimeObserver(timeObserver) }
        timeObserver = nil
        controlObservation = nil
    }

    // MARK: - Cola

    func play(_ songs: [Song], startAt position: Int, shuffled: Bool = false) {
        let playable = songs.filter { $0.isPlayable }
        guard !playable.isEmpty else { return }
        let first = songs.indices.contains(position) && songs[position].isPlayable ? songs[position] : playable[0]
        original = playable
        shuffle = shuffled
        if shuffled {
            queue = Self.shuffled(playable, first: first)
            index = 0
        } else {
            queue = playable
            index = playable.firstIndex(of: first) ?? 0
        }
        load(autoplay: true)
    }

    /// Recupera lo que sonaba al cerrar la app (en pausa, en el mismo punto).
    func restore(_ songs: [Song], index position: Int, at seconds: Double) {
        guard current == nil, songs.indices.contains(position) else { return }
        original = songs
        queue = songs
        index = position
        load(autoplay: false)
        if seconds > 1 { seek(to: seconds) }
        Activity.shared.source = .local
    }

    func toggleShuffle() {
        shuffle.toggle()
        guard let song = current else { return }
        if shuffle {
            queue = Self.shuffled(original, first: song)
            index = 0
        } else {
            queue = original
            index = original.firstIndex(of: song) ?? 0
        }
    }

    func cycleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
    }

    static func shuffled(_ songs: [Song], first: Song?) -> [Song] {
        var result = songs.shuffled()
        if let first, let at = result.firstIndex(of: first) {
            result.remove(at: at)
            result.insert(first, at: 0)
        }
        return result
    }

    // MARK: - Controles

    func play() {
        guard current != nil else { return }
        if player.currentItem == nil { load(autoplay: false) }
        YouTubePlayer.shared.pauseForOtherAudio()
        Activity.shared.source = .local
        pendingPause = false
        Log.timed("pantalla bloqueada") { takeNowPlaying() }
        if AppSettings.shared.smoothPause && !isCrossfading {
            // Entra suave (0,35 s) en vez de golpe.
            let from = player.rate == 0 ? Float(0) : player.volume
            player.volume = from
            Log.timed("play") { player.play() }
            let target = player
            ramp.run(duration: 0.35, step: { p in target.volume = from + (1 - from) * p })
        } else {
            ramp.cancel()
            player.volume = 1
            Log.timed("play") { player.play() }
        }
        Log.timed("ahora suena") { updateNowPlaying() }
    }

    /// Pausa. Con «fundidos suaves» baja el volumen antes (o en `fade` segundos, para el temporizador).
    func pause(fade: Double? = nil) {
        guard player.rate != 0 || isPlaying else { return }
        if isCrossfading { finishCrossfade() }
        let seconds = fade ?? (AppSettings.shared.smoothPause ? 0.25 : 0)
        guard seconds > 0 else {
            ramp.cancel()
            player.pause()
            player.volume = 1
            updateNowPlaying()
            return
        }
        pendingPause = true
        let target = player
        let from = target.volume
        ramp.run(duration: seconds, step: { p in target.volume = from * (1 - p) }, done: { [weak self] in
            guard let self, self.pendingPause, target === self.player else { return }
            self.pendingPause = false
            target.pause()
            target.volume = 1
            self.updateNowPlaying()
        })
    }

    func toggle() { (isPlaying && !pendingPause) ? pause() : play() }

    func next() {
        guard !queue.isEmpty else { return }
        if isCrossfading { finishCrossfade() }
        index = (index + 1) % queue.count
        load(autoplay: true)
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if isCrossfading { finishCrossfade() }
        if elapsed > 3 || index == 0 {
            seek(to: 0)
        } else {
            index -= 1
            load(autoplay: true)
        }
    }

    /// Salta a una canción de la cola.
    func jump(to position: Int) {
        guard queue.indices.contains(position) else { return }
        if isCrossfading { finishCrossfade() }
        index = position
        load(autoplay: true)
    }

    func seek(to seconds: Double) {
        let t = max(0, seconds)
        elapsed = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.updateNowPlaying() }
        }
    }

    /// Para del todo y vacía la cola.
    func stop() {
        if isCrossfading { finishCrossfade() }
        ramp.cancel()
        player.pause()
        statusObservation = nil
        player.replaceCurrentItem(with: nil)
        queue = []
        original = []
        index = 0
        elapsed = 0
        duration = 0
        releaseNowPlaying()
    }

    private func load(autoplay: Bool) {
        guard let song = current, let url = song.url else { return }
        let item = makeItem(song, url: url)
        Log.timed("cargar canción") { player.replaceCurrentItem(with: item) }
        elapsed = 0
        duration = song.duration
        if autoplay { play() } else { updateNowPlaying() }
    }

    private func makeItem(_ song: Song, url: URL) -> AVPlayerItem {
        let item = AVPlayerItem(url: url)
        EQTap.attach(to: item)   // ecualizador y volumen uniforme (sin efecto si están apagados)
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            DispatchQueue.main.async { self?.itemFailed(song, error: item.error) }
        }
        return item
    }

    private func itemFailed(_ song: Song, error: Error?) {
        let ns = error as NSError?
        let cause = (ns?.userInfo[NSUnderlyingErrorKey] as? NSError).map { " ← \($0.domain) \($0.code)" } ?? ""
        Log.add("No se pudo reproducir «\(song.title)»: \(ns?.domain ?? "-") \(ns?.code ?? 0)\(cause)")
        guard current == song else { return }
        if queue.count > 1 { next() } else { player.pause() }
    }

    // MARK: - Fundido entre canciones

    /// Siguiente canción para el fundido (nil = no hay o no toca fundir).
    private var upcomingIndex: Int? {
        if index + 1 < queue.count { return index + 1 }
        if repeatMode == .all, !queue.isEmpty { return 0 }
        return nil
    }

    private func checkCrossfade() {
        let fade = AppSettings.shared.crossfade
        guard fade > 0, !isCrossfading, !pendingPause, isPlaying, repeatMode != .one, !stopAfterCurrent,
              duration > fade * 2 + 2, duration - elapsed <= fade, elapsed > 1,
              let nextIndex = upcomingIndex, let url = queue[nextIndex].url else { return }
        startCrossfade(to: nextIndex, song: queue[nextIndex], url: url, seconds: max(1, duration - elapsed))
    }

    private func startCrossfade(to nextIndex: Int, song: Song, url: URL, seconds: Double) {
        isCrossfading = true
        let leaving = player
        detach(leaving)
        outgoing = leaving
        let entering = AVPlayer()
        player = entering
        attach(entering)
        index = nextIndex
        entering.volume = 0
        entering.replaceCurrentItem(with: makeItem(song, url: url))
        elapsed = 0
        duration = song.duration
        entering.play()
        updateNowPlaying()
        let startVolume = leaving.volume
        crossRamp.run(duration: seconds, step: { p in
            let v = VolumeRamp.crossfade(p)
            leaving.volume = startVolume * v.outgoing
            entering.volume = v.incoming
        }, done: { [weak self] in self?.finishCrossfade() })
    }

    /// Termina el fundido ya: la canción que entra queda sola y a volumen normal.
    private func finishCrossfade() {
        crossRamp.cancel()
        outgoing?.pause()
        outgoing?.replaceCurrentItem(with: nil)
        outgoing = nil
        player.volume = 1
        isCrossfading = false
    }

    @objc private func itemEnded(_ note: Notification) {
        DispatchQueue.main.async {
            guard let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
            if self.stopAfterCurrent {
                self.stopAfterCurrent = false
                if let next = self.upcomingIndex { self.index = next }
                self.load(autoplay: false)
                SleepTimer.shared.finished()
                return
            }
            switch self.repeatMode {
            case .one:
                self.seek(to: 0)
                self.player.play()
            case .all:
                self.next()
            case .off:
                if self.index + 1 < self.queue.count {
                    self.next()
                } else {
                    self.index = 0
                    self.load(autoplay: false)
                }
            }
        }
    }

    // MARK: - Segundo plano, llamadas, Siri, auriculares

    /// Al salir de la app o bloquear: el audio sigue en modo «reproducción»
    /// (otra parte de iOS, como el reproductor web, puede haberlo cambiado a uno que se calla).
    @objc private func leavingApp() {
        guard isPlaying, !pendingPause, Activity.shared.source == .local else { return }
        let category = AVAudioSession.sharedInstance().category
        if category != .playback { Log.add("Modo de audio era \(category.rawValue): se corrige") }
        AudioSessionSetup.activate()
        let playing = player
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, playing === self.player, !self.pendingPause, !self.resumeAfterInterruption,
                  Activity.shared.source == .local, playing.currentItem != nil,
                  playing.timeControlStatus == .paused else { return }
            Log.add("iOS pausó tu música al salir: se reanuda")
            playing.play()
        }
    }

    @objc private func interruption(_ note: Notification) {
        guard let info = note.userInfo, let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
        DispatchQueue.main.async {
            if type == .began {
                self.resumeAfterInterruption = self.isPlaying && self.ownsNowPlaying
            } else {
                if options.contains(.shouldResume) && self.resumeAfterInterruption {
                    AudioSessionSetup.reactivate()
                    self.player.play()
                }
                self.resumeAfterInterruption = false
            }
        }
    }

    @objc private func routeChanged(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
        DispatchQueue.main.async {
            // Se desconectaron los auriculares o el coche.
            guard Activity.shared.source == .local else { return }
            if AppSettings.shared.pauseOnDisconnect {
                self.pause(fade: 0.01)
            } else if self.isPlaying || self.resumeAfterInterruption {
                self.player.play()
            }
        }
    }

    // MARK: - Pantalla bloqueada y coche

    private func takeNowPlaying() {
        guard !ownsNowPlaying else { return }
        ownsNowPlaying = true
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.previous(); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: event.positionTime)
            return .success
        }
        [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand, c.nextTrackCommand,
         c.previousTrackCommand, c.changePlaybackPositionCommand].forEach { $0.isEnabled = true }
    }

    /// YouTube pasa a sonar: la pantalla bloqueada pasa a ser suya.
    func releaseNowPlaying() {
        guard ownsNowPlaying else { return }
        ownsNowPlaying = false
        let c = MPRemoteCommandCenter.shared()
        [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand, c.nextTrackCommand,
         c.previousTrackCommand, c.changePlaybackPositionCommand].forEach { $0.removeTarget(nil) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func updateNowPlaying() {
        guard ownsNowPlaying, let song = current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: index,
            MPNowPlayingInfoPropertyPlaybackQueueCount: queue.count
        ]
        if let existing = MPNowPlayingInfoCenter.default().nowPlayingInfo,
           existing[MPMediaItemPropertyTitle] as? String == song.title,
           let art = existing[MPMediaItemPropertyArtwork] {
            info[MPMediaItemPropertyArtwork] = art
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        Task { [weak self] in
            guard let image = await ArtworkLoader.shared.image(for: song) else { return }
            await MainActor.run {
                guard let self, self.ownsNowPlaying, self.current == song,
                      var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            }
        }
    }
}
