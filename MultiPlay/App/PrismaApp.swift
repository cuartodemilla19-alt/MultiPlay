import AVFoundation
import SwiftUI

/// Prisma 3: dos cosas bien hechas.
/// 1. Tu música guardada (archivos importados y la biblioteca del iPhone).
/// 2. Música de YouTube sin anuncios, en un reproductor como el de Spotify, que sigue sonando
///    con el móvil bloqueado.
@main
struct PrismaApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        AudioSessionSetup.activate()
        _ = SoundSettings.shared   // ecualizador listo antes de la primera canción
        _ = AppSettings.shared
        _ = LocalPlayer.shared
        _ = YouTubePlayer.shared
        _ = DrivingMode.shared
        let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        LocalLibrary.shared.reload {
            // «Seguir donde lo dejaste» (no durante las pruebas automáticas).
            if !testing { DispatchQueue.main.async { PlaybackMemory.restoreIfWanted() } }
        }
        if !testing {
            PlaybackMemory.start()
            // Sugerencias «Para ti» al abrir (si las guardadas tienen más de unas horas).
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { ForYou.shared.refreshIfStale() }
        }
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
            if session.category != .playback || session.mode != .default || !session.categoryOptions.isEmpty {
                try session.setCategory(.playback, mode: .default, options: [])
            }
        } catch {
            Log.add("Sesión de audio: \(error.localizedDescription)")
        }
        reactivate()
    }

    /// Activar la sesión puede tardar (bloquea): nunca en el hilo principal, para que la app no se congele.
    static func reactivate() {
        DispatchQueue.global(qos: .userInitiated).async {
            let start = CFAbsoluteTimeGetCurrent()
            do { try AVAudioSession.sharedInstance().setActive(true) } catch {
                Log.add("Activar audio: \(error.localizedDescription)")
            }
            let took = CFAbsoluteTimeGetCurrent() - start
            if took > 0.3 { Log.add(String(format: "Activar audio tardó %.1f s", took)) }
        }
    }
}

/// Registro corto para entender fallos (YouTube → ⋯ → Registro).
final class Log: ObservableObject {
    static let shared = Log()
    @Published private(set) var lines: [String] = []
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd/MM HH:mm:ss"
        return f
    }()
    /// Se guarda en el iPhone para poder enviarlo después (p. ej. tras un viaje con CarPlay),
    /// aunque iOS haya cerrado la app entre medias.
    private let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("registro.txt")
    private let disk = DispatchQueue(label: "prisma.log", qos: .utility)
    private var saveScheduled = false

    init() {
        if let saved = try? String(contentsOf: file, encoding: .utf8), !saved.isEmpty {
            lines = Array(saved.components(separatedBy: "\n").suffix(250)) + ["—— la app se abrió de nuevo ——"]
        }
    }

    static func add(_ text: String) { shared.write(text) }

    /// Ejecuta y apunta en el registro si algo tarda demasiado en el hilo principal.
    @discardableResult
    static func timed<T>(_ label: String, _ work: () throws -> T) rethrows -> T {
        let start = CFAbsoluteTimeGetCurrent()
        defer {
            let took = CFAbsoluteTimeGetCurrent() - start
            if took > 0.2 { add(String(format: "Lento: %@ %.2f s", label, took)) }
        }
        return try work()
    }

    func write(_ text: String) {
        let line = "\(formatter.string(from: Date()))  \(text)"
        #if DEBUG
        print("[LOG] " + line)
        #endif
        if Thread.isMainThread { append(line) } else { DispatchQueue.main.async { self.append(line) } }
    }

    private func append(_ line: String) {
        lines.append(line)
        if lines.count > 300 { lines.removeFirst(lines.count - 300) }
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.saveScheduled = false
            let text = self.text
            let file = self.file
            self.disk.async { try? text.write(to: file, atomically: true, encoding: .utf8) }
        }
    }

    var text: String { lines.joined(separator: "\n") }
}
