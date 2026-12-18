import AVFoundation
import CarPlay
import XCTest
@testable import MultiPlay

/// Ajustes, volumen uniforme, fundido, temporizador, «seguir donde lo dejaste» y CarPlay.
final class ExperienceTests: XCTestCase {
    private let suite = "ExperienceTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        SleepTimer.shared.cancel()
        DSPParams.shared.set(enabled: SoundSettings.shared.enabled, gains: SoundSettings.shared.gains,
                             preamp: SoundSettings.shared.preamp, balance: 0, mono: false, limiter: true)
        super.tearDown()
    }

    // MARK: - Ajustes

    func testSettingsHaveSafeDefaultsAndAreRemembered() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.crossfade, 0, "Sin fundido por defecto")
        XCTAssertTrue(settings.audioOnly, "Solo audio por defecto (no se corta al bloquear)")
        XCTAssertEqual(settings.youtubeQuality, .datos)
        XCTAssertTrue(settings.resumeOnLaunch)
        XCTAssertTrue(settings.pauseOnDisconnect)
        XCTAssertFalse(settings.drivingAutoOpen)

        settings.crossfade = 6
        settings.smoothPause = false
        settings.drivingAutoOpen = true
        settings.autoRadio = false
        let reopened = AppSettings(defaults: defaults)
        XCTAssertEqual(reopened.crossfade, 6)
        XCTAssertFalse(reopened.smoothPause)
        XCTAssertTrue(reopened.drivingAutoOpen)
        XCTAssertFalse(reopened.autoRadio)

        defaults.set(99.0, forKey: "set.crossfade")
        XCTAssertEqual(AppSettings(defaults: defaults).crossfade, 12, "El fundido se limita a 12 s")
    }

    func testSoundExtrasAreRemembered() {
        let sound = SoundSettings(defaults: defaults)
        XCTAssertFalse(sound.normalize)
        sound.normalize = true
        sound.mono = true
        sound.balance = -0.4
        let reopened = SoundSettings(defaults: defaults)
        XCTAssertTrue(reopened.normalize)
        XCTAssertTrue(reopened.mono)
        XCTAssertEqual(reopened.balance, -0.4, accuracy: 0.001)
    }

    // MARK: - Fundido

    func testCrossfadeKeepsTheSameLoudness() {
        XCTAssertEqual(VolumeRamp.crossfade(0).outgoing, 1, accuracy: 0.001)
        XCTAssertEqual(VolumeRamp.crossfade(0).incoming, 0, accuracy: 0.001)
        XCTAssertEqual(VolumeRamp.crossfade(1).outgoing, 0, accuracy: 0.001)
        XCTAssertEqual(VolumeRamp.crossfade(1).incoming, 1, accuracy: 0.001)
        for p in stride(from: Float(0), through: 1, by: 0.1) {
            let v = VolumeRamp.crossfade(p)
            XCTAssertEqual(v.outgoing * v.outgoing + v.incoming * v.incoming, 1, accuracy: 0.001,
                           "Potencia constante durante el cruce")
        }
    }

    func testVolumeRampReachesTheEnd() {
        let ramp = VolumeRamp()
        var last: Float = -1
        var finished = false
        ramp.run(duration: 0.2, step: { last = $0 }, done: { finished = true })
        XCTAssertTrue(spin(2) { finished })
        XCTAssertEqual(last, 1)
    }

    // MARK: - Volumen uniforme

    func testUniformVolumeEvensOutQuietAndLoudSongs() throws {
        XCTAssertEqual(try levelRatio(amplitude: 0.03, normalize: false), 1, accuracy: 0.01, "Apagado no cambia nada")
        XCTAssertGreaterThan(try levelRatio(amplitude: 0.03, normalize: true), 2, "Una canción baja debe subir")
        XCTAssertLessThan(try levelRatio(amplitude: 0.8, normalize: true), 0.5, "Una canción muy alta debe bajar")
        let medium = try levelRatio(amplitude: 0.17, normalize: true)
        XCTAssertEqual(medium, 1, accuracy: 0.25, "Una canción ya en su punto casi no cambia")
    }

    /// Pasa unos 6 s de un tono de 440 Hz y devuelve cuánto cambia su volumen al final.
    private func levelRatio(amplitude: Float, normalize: Bool) throws -> Double {
        DSPParams.shared.set(enabled: false, gains: Array(repeating: 0, count: 10), preamp: 0,
                             balance: 0, mono: false, limiter: true, normalize: normalize)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let frames: AVAudioFrameCount = 4096
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        let context = TapContext()
        context.prepare(format.streamDescription.pointee)
        let step: Float = 2 * Float.pi * 440 / 44100
        var phase = 0
        var rms: Double = 0
        for _ in 0..<65 {
            buffer.frameLength = frames
            let channels = try XCTUnwrap(buffer.floatChannelData)
            for i in 0..<Int(frames) {
                let x = amplitude * sinf(step * Float(phase + i))
                channels[0][i] = x
                channels[1][i] = x
            }
            phase += Int(frames)
            context.process(UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList), frames: Int(frames))
            var sum: Double = 0
            for i in 0..<Int(frames) { sum += Double(channels[0][i] * channels[0][i]) }
            rms = (sum / Double(frames)).squareRoot()
        }
        return rms / (Double(amplitude) / 2.0.squareRoot())
    }

    // MARK: - Temporizador

    func testSleepTimer() {
        let timer = SleepTimer.shared
        XCTAssertFalse(timer.isActive)
        timer.start(minutes: 15)
        XCTAssertTrue(timer.isActive)
        XCTAssertEqual(timer.mode, .minutes(15))
        XCTAssertGreaterThan(timer.remaining, 14 * 60)
        timer.startEndOfSong()
        XCTAssertEqual(timer.mode, .endOfSong)
        XCTAssertTrue(LocalPlayer.shared.stopAfterCurrent)
        timer.cancel()
        XCTAssertFalse(timer.isActive)
        XCTAssertFalse(LocalPlayer.shared.stopAfterCurrent, "Cancelar quita «al acabar la canción»")
    }

    // MARK: - Seguir donde lo dejaste

    func testSavedPlaybackIsReadBack() throws {
        let song = YouTubeSong(id: "dQw4w9WgXcQ", title: "Canción", artist: "Artista", album: "", duration: 212,
                               thumbnail: "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg")
        let saved = PlaybackMemory.Saved(source: "youtube", youtube: [song], local: [], index: 0, elapsed: 93.5)
        defaults.set(try JSONEncoder().encode(saved), forKey: PlaybackMemory.key)
        XCTAssertEqual(PlaybackMemory.load(defaults), saved)
        defaults.set(Data("basura".utf8), forKey: PlaybackMemory.key)
        XCTAssertNil(PlaybackMemory.load(defaults), "Datos dañados no deben romper la app")
    }

    // MARK: - CarPlay

    func testCarPlayRowsPlayOnTap() {
        let songs = (0..<3).map { i in
            YouTubeSong(id: "abcdefghij\(i)", title: "Canción \(i)", artist: i == 1 ? "" : "Artista",
                        album: "", duration: 200, thumbnail: "")
        }
        let carPlay = CarPlaySceneDelegate()
        let rows = carPlay.youtubeRows(songs)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].text, "Canción 0")
        XCTAssertEqual(rows[1].detailText, "Unlimited", "Sin artista se muestra el origen")

        var done = false
        rows[2].handler?(rows[2]) { done = true }
        XCTAssertTrue(done, "CarPlay espera que se cierre la acción")
        XCTAssertEqual(YouTubePlayer.shared.current?.id, songs[2].id, "Tocar una canción en CarPlay la pone")
        XCTAssertEqual(Activity.shared.source, .youtube)
        YouTubePlayer.shared.pause()
    }

    func testCarPlayListsStayShort() {
        let many = (0..<150).map { i in
            YouTubeSong(id: String(format: "abcdefg%04d", i), title: "Canción \(i)", artist: "A",
                        album: "", duration: 100, thumbnail: "")
        }
        let rows = CarPlaySceneDelegate().youtubeRows(many)
        XCTAssertFalse(rows.isEmpty)
        XCTAssertLessThanOrEqual(rows.count, min(CPListTemplate.maximumItemCount, 60))
    }
}
