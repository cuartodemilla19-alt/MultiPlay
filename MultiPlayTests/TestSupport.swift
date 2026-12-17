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
