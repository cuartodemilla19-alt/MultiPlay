import AVFoundation
import MediaPlayer
import UIKit

/// Reproductor de música local con cola.
/// - Archivos importados y canciones sin DRM de la app Música → AVPlayer.
/// - Canciones protegidas de Apple Music / en la nube → reproductor del sistema (applicationQueuePlayer).
final class LocalPlayer: ObservableObject {
    static let shared = LocalPlayer()

    @Published private(set) var queue: [Track] = []
    @Published private(set) var index = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var artwork: UIImage?

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }

    private let player = AVPlayer()
    private lazy var systemPlayer: MPMusicPlayerController = {
        let p = MPMusicPlayerController.applicationQueuePlayer
        p.beginGeneratingPlaybackNotifications()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(systemStateChanged),
                                               name: .MPMusicPlayerControllerPlaybackStateDidChange,
                                               object: p)
        return p
    }()
    private var usingSystem = false
    private var systemStartedAt = Date.distantPast
    private var timer: Timer?

    private init() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(itemDidFinish(_:)),
                                               name: .AVPlayerItemDidPlayToEndTime,
                                               object: nil)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    }

    func play(queue: [Track], startAt i: Int) {
        guard queue.indices.contains(i) else { return }
        self.queue = queue
        index = i
        load()
        resume()
    }

    func resume() {
        guard current != nil else { return }
        AudioRouter.shared.activate(.local)
        if usingSystem {
            systemStartedAt = Date()
            systemPlayer.play()
        } else {
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play()
        }
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        if usingSystem { systemPlayer.pause() }
        isPlaying = false
        updateNowPlaying()
    }

    func next() {
        guard !queue.isEmpty else { return }
        if index + 1 < queue.count {
            index += 1
            load()
            resume()
        } else {
            pause()
            seek(to: 0)
        }
    }

    func previous() {
        if elapsed > 3 || index == 0 { seek(to: 0); return }
        index -= 1
        load()
        resume()
    }

    func seek(to seconds: Double) {
        if usingSystem {
            systemPlayer.currentPlaybackTime = seconds
        } else {
            player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        }
        elapsed = seconds
        updateNowPlaying()
    }

    private func load() {
        guard let track = current else { return }
        elapsed = 0
        duration = track.duration
        artwork = nil

        if let url = track.playableURL {
            if usingSystem {
                usingSystem = false
                systemPlayer.stop()
            }
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
        } else if let item = track.mediaItem {
            player.replaceCurrentItem(with: nil)
            usingSystem = true
            systemStartedAt = Date()
            systemPlayer.setQueue(with: MPMediaItemCollection(items: [item]))
        } else {
            player.replaceCurrentItem(with: nil)
        }

        Task {
            let image = await track.loadArtwork()
            await MainActor.run {
                guard self.current == track else { return }
                self.artwork = image
                self.updateNowPlaying()
            }
        }
    }

    private func tick() {
        guard isPlaying else { return }
        if usingSystem {
            let t = systemPlayer.currentPlaybackTime
            elapsed = t.isFinite ? t : 0
        } else {
            let t = player.currentTime().seconds
            elapsed = t.isFinite ? t : 0
            if let d = player.currentItem?.duration.seconds, d.isFinite { duration = d }
        }
    }

    @objc private func itemDidFinish(_ note: Notification) {
        guard (note.object as? AVPlayerItem) === player.currentItem else { return }
        DispatchQueue.main.async { self.next() }
    }

    @objc private func systemStateChanged() {
        DispatchQueue.main.async {
            // Ignora los cambios de estado transitorios justo después de cargar/reproducir.
            guard self.usingSystem, Date().timeIntervalSince(self.systemStartedAt) > 2 else { return }
            switch self.systemPlayer.playbackState {
            case .stopped:
                if self.isPlaying { self.next() }
            case .paused:
                if self.isPlaying && self.systemPlayer.nowPlayingItem == nil {
                    self.next()   // terminó la canción
                } else {
                    self.isPlaying = false
                    self.updateNowPlaying()
                }
            case .playing:
                if !self.isPlaying {
                    self.isPlaying = true
                    self.updateNowPlaying()
                }
            default:
                break
            }
        }
    }

    private func updateNowPlaying() {
        guard AudioRouter.shared.active == .local, let t = current else { return }
        NowPlaying.publish(title: t.title, artist: t.artist, album: t.album,
                           duration: duration, elapsed: elapsed,
                           isPlaying: isPlaying, artwork: artwork)
    }
}
