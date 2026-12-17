import AVFoundation
import MediaPlayer
import UIKit

enum RepeatMode: Int {
    case off, all, one
}

/// Reproductor de la música guardada. Sigue sonando con la pantalla bloqueada y se controla
/// desde la pantalla bloqueada, el Centro de control y los auriculares.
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

    let player = AVPlayer()
    private var original: [Song] = []
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var controlObservation: NSKeyValueObservation?
    private var resumeAfterInterruption = false
    /// La pantalla bloqueada muestra esta música (si no, la de YouTube).
    private(set) var ownsNowPlaying = false

    private override init() {
        super.init()
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                                                      queue: .main) { [weak self] time in
            guard let self else { return }
            let t = CMTimeGetSeconds(time)
            if t.isFinite, abs(t - self.elapsed) > 0.2 { self.elapsed = t }
            if let d = self.player.currentItem?.duration, d.isNumeric {
                let seconds = CMTimeGetSeconds(d)
                if seconds.isFinite, seconds > 0, abs(seconds - self.duration) > 0.5 { self.duration = seconds }
            }
        }
        controlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                let playing = player.timeControlStatus != .paused
                if playing != self.isPlaying {
                    self.isPlaying = playing
                    self.updateNowPlaying()
                }
            }
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(itemEnded(_:)), name: .AVPlayerItemDidPlayToEndTime, object: nil)
        center.addObserver(self, selector: #selector(interruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(routeChanged(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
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
        Log.timed("pantalla bloqueada") { takeNowPlaying() }
        Log.timed("play") { player.play() }
        Log.timed("ahora suena") { updateNowPlaying() }
    }

    func pause() {
        guard player.rate != 0 || isPlaying else { return }
        player.pause()
        updateNowPlaying()
    }

    func toggle() { isPlaying ? pause() : play() }

    func next() {
        guard !queue.isEmpty else { return }
        index = (index + 1) % queue.count
        load(autoplay: true)
    }

    func previous() {
        guard !queue.isEmpty else { return }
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
        let item = AVPlayerItem(url: url)
        EQTap.attach(to: item)   // ecualizador (sin efecto mientras esté apagado)
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            DispatchQueue.main.async { self?.itemFailed(song, error: item.error) }
        }
        Log.timed("cargar canción") { player.replaceCurrentItem(with: item) }
        elapsed = 0
        duration = song.duration
        if autoplay { play() } else { updateNowPlaying() }
    }

    private func itemFailed(_ song: Song, error: Error?) {
        let ns = error as NSError?
        let cause = (ns?.userInfo[NSUnderlyingErrorKey] as? NSError).map { " ← \($0.domain) \($0.code)" } ?? ""
        Log.add("No se pudo reproducir «\(song.title)»: \(ns?.domain ?? "-") \(ns?.code ?? 0)\(cause)")
        guard current == song else { return }
        if queue.count > 1 { next() } else { player.pause() }
    }

    @objc private func itemEnded(_ note: Notification) {
        DispatchQueue.main.async {
            guard let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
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

    // MARK: - Llamadas, Siri, auriculares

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
        DispatchQueue.main.async { self.pause() }   // se desconectaron los auriculares
    }

    // MARK: - Pantalla bloqueada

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
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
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
