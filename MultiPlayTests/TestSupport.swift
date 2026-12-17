import AVFoundation
import XCTest

/// Deja correr el bucle principal hasta que se cumpla la condición (o se acabe el tiempo).
@discardableResult
func spin(_ timeout: TimeInterval, until condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if condition() { return true }
        let before = Date()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        let took = Date().timeIntervalSince(before)
        if took > 1 { print(String(format: "[T] hilo principal bloqueado %.1f s", took)) }
    }
    return condition()
}

/// Crea un archivo de audio de prueba (un pitido) para no depender de música real.
func makeTone(named name: String, seconds: Double, in folder: URL) throws -> URL {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(name)
    try? FileManager.default.removeItem(at: url)
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 44_100,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false
    ]
    let file = try AVAudioFile(forWriting: url, settings: settings)
    let frames = AVAudioFrameCount(44_100 * seconds)
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)!
    buffer.frameLength = frames
    if let samples = buffer.floatChannelData?[0] {
        for i in 0..<Int(frames) { samples[i] = 0.2 * sin(Float(i) * 2 * .pi * 440 / 44_100) }
    }
    try file.write(from: buffer)
    return url
}

/// Vigila el hilo principal: si se queda bloqueado más de 4 s, imprime en qué está atascado
/// (su pila de llamadas), para saber exactamente qué congela la app.
enum MainThreadWatchdog {
    private static var started = false
    private static var mainThread: pthread_t?
    private static let frames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 128)

    static func start() {
        guard !started, Thread.isMainThread else { return }
        started = true
        mainThread = pthread_self()
        signal(SIGUSR1) { _ in
            let count = backtrace(MainThreadWatchdog.frames, 128)
            backtrace_symbols_fd(MainThreadWatchdog.frames, count, STDOUT_FILENO)
            let end = "[BT] fin de la pila\n"
            _ = end.withCString { write(STDOUT_FILENO, $0, strlen($0)) }
        }
        let thread = Thread {
            while true {
                var answered = false
                let lock = NSLock()
                DispatchQueue.main.async { lock.lock(); answered = true; lock.unlock() }
                Thread.sleep(forTimeInterval: 4)
                lock.lock(); let ok = answered; lock.unlock()
                guard !ok, let main = mainThread else { continue }
                print("[BT] hilo principal bloqueado; su pila:")
                fflush(stdout)
                pthread_kill(main, SIGUSR1)
                // Espera a que se desbloquee antes de volver a vigilar.
                while true {
                    Thread.sleep(forTimeInterval: 1)
                    lock.lock(); let back = answered; lock.unlock()
                    if back { break }
                }
            }
        }
        thread.start()
    }
}
