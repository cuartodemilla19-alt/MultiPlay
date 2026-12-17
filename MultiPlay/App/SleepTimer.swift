import Foundation
import QuartzCore

/// Temporizador de apagado: para la música pasado un tiempo o al acabar la canción.
/// Tu música baja el volumen poco a poco antes de parar.
final class SleepTimer: ObservableObject {
    static let shared = SleepTimer()
    static let choices = [5, 15, 30, 45, 60, 90]

    enum Mode: Equatable {
        case off
        case minutes(Int)
        case endOfSong
    }

    @Published private(set) var mode: Mode = .off
    @Published private(set) var endsAt: Date?
    @Published private(set) var remaining: TimeInterval = 0

    private var timer: Timer?

    var isActive: Bool { mode != .off }

    var summary: String {
        switch mode {
        case .off: return "Apagado"
        case .endOfSong: return "Al acabar la canción"
        case .minutes: return "Quedan " + Theme.time(remaining)
        }
    }

    func start(minutes: Int) {
        cancel()
        mode = .minutes(minutes)
        let end = Date().addingTimeInterval(Double(minutes) * 60)
        endsAt = end
        remaining = end.timeIntervalSinceNow
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        Log.add("Temporizador: \(minutes) min")
    }

    func startEndOfSong() {
        cancel()
        mode = .endOfSong
        YouTubePlayer.shared.stopAfterCurrent(true)
        LocalPlayer.shared.stopAfterCurrent = true
        Log.add("Temporizador: al acabar la canción")
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        endsAt = nil
        remaining = 0
        if mode == .endOfSong {
            YouTubePlayer.shared.stopAfterCurrent(false)
            LocalPlayer.shared.stopAfterCurrent = false
        }
        mode = .off
    }

    private func tick() {
        guard let endsAt else { return }
        remaining = max(0, endsAt.timeIntervalSinceNow)
        if remaining <= 0 { finished() }
    }

    /// Se acabó el tiempo (o la canción): para todo.
    func finished() {
        guard mode != .off else { return }
        Log.add("Temporizador: música parada")
        timer?.invalidate()
        timer = nil
        let wasEndOfSong = mode == .endOfSong
        mode = .off
        endsAt = nil
        remaining = 0
        LocalPlayer.shared.stopAfterCurrent = false
        if !wasEndOfSong {
            if LocalPlayer.shared.isPlaying { LocalPlayer.shared.pause(fade: 6) }
            YouTubePlayer.shared.pauseForOtherAudio()
        }
    }
}

/// Sube o baja un valor poco a poco (volumen) a 30 pasos por segundo.
final class VolumeRamp {
    private var timer: Timer?
    var isRunning: Bool { timer != nil }

    /// `step` recibe el avance de 0 a 1.
    func run(duration: Double, step: @escaping (Float) -> Void, done: (() -> Void)? = nil) {
        cancel()
        let start = CACurrentMediaTime()
        step(0)
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
            let progress = Float(min(1, (CACurrentMediaTime() - start) / max(duration, 0.01)))
            step(progress)
            if progress >= 1 {
                timer.invalidate()
                self?.timer = nil
                done?()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
    }

    /// Fundido de potencia constante: el volumen total se nota igual durante el cruce.
    static func crossfade(_ progress: Float) -> (outgoing: Float, incoming: Float) {
        let p = min(max(progress, 0), 1) * .pi / 2
        return (cos(p), sin(p))
    }
}
