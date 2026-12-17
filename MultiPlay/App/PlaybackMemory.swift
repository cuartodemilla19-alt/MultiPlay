import UIKit

/// «Seguir donde lo dejaste»: guarda la cola, la canción y el punto, y al abrir la app los
/// recupera en pausa (al pulsar play sigue en el mismo segundo).
enum PlaybackMemory {
    struct Saved: Codable, Equatable {
        var source: String          // "local" | "youtube"
        var youtube: [YouTubeSong]
        var local: [String]         // ids de canciones guardadas
        var index: Int
        var elapsed: Double
    }

    static let key = "resume.v1"
    private static var timer: Timer?

    /// Empieza a guardar (al salir de la app y cada 20 s mientras suena).
    static func start() {
        let center = NotificationCenter.default
        for name in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification,
                     UIApplication.willTerminateNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in save() }
        }
        let t = Timer(timeInterval: 20, repeats: true) { _ in
            if LocalPlayer.shared.isPlaying || YouTubePlayer.shared.isPlaying { save() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    static func current() -> Saved? {
        switch Activity.shared.source {
        case .youtube:
            let p = YouTubePlayer.shared
            guard p.current != nil else { return nil }
            // Como mucho 100 canciones alrededor de la actual.
            let from = max(0, p.index - 20)
            let to = min(p.queue.count, from + 100)
            return Saved(source: "youtube", youtube: Array(p.queue[from..<to]), local: [],
                         index: p.index - from, elapsed: p.elapsed)
        case .local:
            let p = LocalPlayer.shared
            guard p.current != nil else { return nil }
            return Saved(source: "local", youtube: [], local: p.queue.map(\.id), index: p.index, elapsed: p.elapsed)
        case nil:
            return nil
        }
    }

    static func save(_ defaults: UserDefaults = .standard) {
        guard let saved = current(), let data = try? JSONEncoder().encode(saved) else { return }
        defaults.set(data, forKey: key)
    }

    static func load(_ defaults: UserDefaults = .standard) -> Saved? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    /// Al abrir la app (cuando la biblioteca ya está cargada).
    static func restoreIfWanted() {
        guard AppSettings.shared.resumeOnLaunch, Activity.shared.source == nil, let saved = load() else { return }
        let at = max(0, saved.elapsed - 2)   // un poco antes, para no entrar a mitad de frase
        if saved.source == "youtube" {
            YouTubePlayer.shared.restore(saved.youtube, index: saved.index, at: at)
        } else {
            let byID = Dictionary(LocalLibrary.shared.songs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let songs = saved.local.compactMap { byID[$0] }
            guard saved.local.indices.contains(saved.index), let now = byID[saved.local[saved.index]],
                  let position = songs.firstIndex(of: now) else { return }
            LocalPlayer.shared.restore(songs, index: position, at: at)
        }
        Log.add("Recuperado lo que sonaba (en pausa)")
    }
}
