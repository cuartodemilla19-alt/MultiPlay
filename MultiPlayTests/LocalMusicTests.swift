import XCTest
@testable import MultiPlay

final class LocalMusicTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        MainThreadWatchdog.start()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("prisma-tests-\(UUID().uuidString)")
    }

    override func tearDown() {
        if (testRun?.failureCount ?? 0) > 0 {
            print("[T] registro de la app:\n" + Log.shared.text)
        }
        print("[T] fin \(name)")
        LocalPlayer.shared.stop()
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func song(_ name: String, seconds: Double = 1.0) throws -> Song {
        let url = try makeTone(named: "\(name).wav", seconds: seconds, in: folder)
        return Song(source: .file(url.lastPathComponent), title: name, artist: "Prueba", duration: seconds, url: url)
    }

    func testPlaysAndAdvancesToTheNextSongOnItsOwn() throws {
        let a = try song("A"), b = try song("B")
        let player = LocalPlayer.shared
        player.repeatMode = .off
        let start = Date()
        player.play([a, b], startAt: 0)
        print(String(format: "[T] play(): %.2f s", Date().timeIntervalSince(start)))
        XCTAssertEqual(player.current, a)
        XCTAssertTrue(spin(8) { player.isPlaying }, "La canción no empezó a sonar")
        print(String(format: "[T] sonando tras %.2f s (estado %d)", Date().timeIntervalSince(start), player.player.timeControlStatus.rawValue))
        XCTAssertEqual(Activity.shared.source, .local)
        XCTAssertTrue(spin(6) { player.current == b }, "No pasó sola a la siguiente canción")
    }

    func testControls() throws {
        let a = try song("A", seconds: 4), b = try song("B", seconds: 4), c = try song("C", seconds: 4)
        let player = LocalPlayer.shared
        player.play([a, b, c], startAt: 1)
        XCTAssertEqual(player.current, b)
        XCTAssertTrue(spin(5) { player.isPlaying })

        player.pause()
        XCTAssertTrue(spin(3) { !player.isPlaying }, "Pausa no paró la música")
        player.play()
        XCTAssertTrue(spin(3) { player.isPlaying }, "Reproducir no la reanudó")

        player.next()
        XCTAssertEqual(player.current, c)
        player.next()
        XCTAssertEqual(player.current, a, "Siguiente al final vuelve a la primera")
        player.previous()
        XCTAssertEqual(player.current, a, "Anterior en la primera canción vuelve al inicio")
        player.next()
        player.previous()
        XCTAssertEqual(player.current, a)

        player.seek(to: 2)
        XCTAssertTrue(spin(3) { player.elapsed >= 1.9 }, "No avanzó al segundo 2")
        player.previous()   // pasados 3 s volvería al inicio; aquí estamos en 2 s y es la primera → inicio
        XCTAssertTrue(spin(3) { player.elapsed < 1.5 })
    }

    func testRepeatOneKeepsTheSameSong() throws {
        let a = try song("A"), b = try song("B")
        let player = LocalPlayer.shared
        player.play([a, b], startAt: 0)
        player.repeatMode = .one
        spin(3.5) { false }
        XCTAssertEqual(player.current, a)
        player.repeatMode = .off
    }

    func testSkipsSongsThatCannotPlay() throws {
        let locked = Song(source: .library(42), title: "Protegida", artist: "Apple Music", duration: 200, url: nil)
        let a = try song("A")
        LocalPlayer.shared.play([locked, a], startAt: 0)
        XCTAssertEqual(LocalPlayer.shared.current, a)
        XCTAssertEqual(LocalPlayer.shared.queue.count, 1)
    }

    func testShuffleKeepsTheChosenSongFirst() throws {
        let songs = try (1...12).map { try song("S\($0)", seconds: 0.2) }
        for _ in 0..<5 {
            let first = songs.randomElement()!
            let mixed = LocalPlayer.shuffled(songs, first: first)
            XCTAssertEqual(mixed.first, first)
            XCTAssertEqual(Set(mixed), Set(songs))
        }
        let player = LocalPlayer.shared
        player.play(songs, startAt: 3)
        player.toggleShuffle()
        XCTAssertEqual(player.current, songs[3])
        player.toggleShuffle()
        XCTAssertEqual(player.queue, songs)
        XCTAssertEqual(player.current, songs[3])
    }

    func testImportedFilesAppearAndCanBeDeleted() throws {
        let name = "prisma-prueba-\(UUID().uuidString.prefix(6))"
        let source = try makeTone(named: "\(name).wav", seconds: 0.5, in: folder)
        let library = LocalLibrary.shared

        var done = false
        let start = Date()
        library.importFiles([source]) { done = true }
        XCTAssertTrue(spin(20) { done }, "La importación no terminó")
        print(String(format: "[T] importar: %.1f s", Date().timeIntervalSince(start)))
        let found = try XCTUnwrap(library.imported.first { $0.title == name }, "La canción importada no aparece")
        XCTAssertTrue(found.isPlayable)
        XCTAssertTrue(found.duration > 0.3)

        done = false
        library.delete(found) { done = true }
        XCTAssertTrue(spin(10) { done })
        XCTAssertNil(library.imported.first { $0.title == name })
    }

    func testRecognisesAudioFiles() {
        XCTAssertTrue(LocalLibrary.isAudio(URL(fileURLWithPath: "/a/b.MP3")))
        XCTAssertTrue(LocalLibrary.isAudio(URL(fileURLWithPath: "/a/b.flac")))
        XCTAssertFalse(LocalLibrary.isAudio(URL(fileURLWithPath: "/a/b.pdf")))
    }
}
