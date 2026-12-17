import AVFoundation
import SwiftUI

/// Prisma 3: dos cosas bien hechas.
/// 1. Tu música guardada (archivos importados y la biblioteca del iPhone).
/// 2. YouTube, con bloqueo de anuncios como Brave, que sigue sonando con el móvil bloqueado.
@main
struct PrismaApp: App {
    init() {
        AudioSessionSetup.activate()
        _ = LocalPlayer.shared
        _ = YouTubeBrowser.shared
        LocalLibrary.shared.reload()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
        }
    }
}

enum AudioSessionSetup {
    /// Categoría "reproducción": suena con el interruptor de silencio puesto y con la pantalla bloqueada.
    static func activate() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            Log.add("Sesión de audio: \(error.localizedDescription)")
        }
    }
}

/// Registro corto para entender fallos (YouTube → ⋯ → Registro).
final class Log: ObservableObject {
    static let shared = Log()
    @Published private(set) var lines: [String] = []
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static func add(_ text: String) { shared.write(text) }

    func write(_ text: String) {
        let line = "\(formatter.string(from: Date()))  \(text)"
        if Thread.isMainThread { append(line) } else { DispatchQueue.main.async { self.append(line) } }
    }

    private func append(_ line: String) {
        lines.append(line)
        if lines.count > 300 { lines.removeFirst(lines.count - 300) }
    }

    var text: String { lines.joined(separator: "\n") }
}
