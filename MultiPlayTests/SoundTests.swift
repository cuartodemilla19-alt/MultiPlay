import AVFoundation
import XCTest
@testable import MultiPlay

/// Ecualizador: ajustes guardados y, sobre todo, que de verdad cambia el sonido.
final class SoundTests: XCTestCase {
    private let suite = "SoundTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        // Deja el procesado como al abrir la app.
        DSPParams.shared.set(enabled: SoundSettings.shared.enabled, gains: SoundSettings.shared.gains,
                             preamp: SoundSettings.shared.preamp, balance: 0, mono: false, limiter: true)
        super.tearDown()
    }

    func testPresetTurnsOnAndIsRemembered() throws {
        let settings = SoundSettings(defaults: defaults)
        XCTAssertFalse(settings.enabled, "apagado por defecto")
        let rock = try XCTUnwrap(SoundSettings.presets.first { $0.name == "Rock" })
        settings.apply(rock)
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.gains, rock.gains)

        let reopened = SoundSettings(defaults: defaults)
        XCTAssertTrue(reopened.enabled)
        XCTAssertEqual(reopened.gains, rock.gains)
        XCTAssertEqual(reopened.preamp, rock.preamp)
        XCTAssertEqual(reopened.presetName, "Rock")
    }

    func testBandsAreLimitedAndMarkedCustom() {
        let settings = SoundSettings(defaults: defaults)
        settings.setGain(40, band: 3)
        XCTAssertEqual(settings.gains[3], 12)
        settings.setGain(-3.26, band: 0)
        XCTAssertEqual(settings.gains[0], -3.5)
        settings.setGain(5, band: 99)
        XCTAssertEqual(settings.gains.count, 10)
        XCTAssertEqual(settings.presetName, "Personalizado")
        settings.reset()
        XCTAssertTrue(settings.isFlat)
    }

    func testEqualizerChangesTheSound() throws {
        // Sin ecualizar: el sonido sale igual.
        XCTAssertEqual(try loudnessRatio(enabled: false, bassGain: 12), 1, accuracy: 0.01)
        // +12 dB en 62 Hz: un tono grave de 62 Hz sale mucho más fuerte.
        XCTAssertGreaterThan(try loudnessRatio(enabled: true, bassGain: 12), 2.5)
        // −12 dB: mucho más flojo.
        XCTAssertLessThan(try loudnessRatio(enabled: true, bassGain: -12), 0.4)
    }

    /// Pasa un tono de 62 Hz por el ecualizador y devuelve cuánto cambia su volumen.
    private func loudnessRatio(enabled: Bool, bassGain: Float) throws -> Double {
        var gains = [Float](repeating: 0, count: 10)
        gains[1] = bassGain
        DSPParams.shared.set(enabled: enabled, gains: gains, preamp: 0, balance: 0, mono: false, limiter: true)

        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let frames: AVAudioFrameCount = 8192
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let channels = try XCTUnwrap(buffer.floatChannelData)
        let step: Float = 2 * Float.pi * 62 / 44100
        for c in 0..<2 {
            for i in 0..<Int(frames) {
                channels[c][i] = 0.1 * sinf(step * Float(i))
            }
        }
        let context = TapContext()
        context.prepare(format.streamDescription.pointee)
        context.process(UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList), frames: Int(frames))

        // Medido tras el arranque del filtro.
        var sum: Double = 0
        for i in 2048..<Int(frames) { sum += Double(channels[0][i] * channels[0][i]) }
        let rms = (sum / Double(Int(frames) - 2048)).squareRoot()
        return rms / (0.1 / 2.0.squareRoot())
    }
}
