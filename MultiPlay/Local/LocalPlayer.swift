import AVFoundation
import UIKit

/// Reproductor de archivos locales con cola.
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
    private var timeObserver: Any?

    private init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                                                      queue: .main) { [weak self] time in
            guard let self else { return }
            self.elapsed = time.seconds.isFinite ? time.seconds : 0
            if let d = self.player.currentItem?.duration.seconds, d.isFinite { self.duration = d }
        }
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(itemDidFinish(_:)),
                                               name: .AVPlayerItemDidPlayToEndTime,
                                               object: nil)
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
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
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
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        elapsed = seconds
        updateNowPlaying()
    }

    private func load() {
        guard let track = current else { return }
        player.replaceCurrentItem(with: AVPlayerItem(url: track.url))
        elapsed = 0
        duration = track.duration
        artwork = nil
        Task {
            let image = await track.loadArtwork()
            await MainActor.run {
                guard self.current == track else { return }
                self.artwork = image
                self.updateNowPlaying()
            }
        }
    }

    @objc private func itemDidFinish(_ note: Notification) {
        guard (note.object as? AVPlayerItem) === player.currentItem else { return }
        DispatchQueue.main.async { self.next() }
    }

    private func updateNowPlaying() {
        guard AudioRouter.shared.active == .local, let t = current else { return }
        NowPlaying.publish(title: t.title, artist: t.artist, album: t.album,
                           duration: duration, elapsed: elapsed,
                           isPlaying: isPlaying, artwork: artwork)
    }
}
