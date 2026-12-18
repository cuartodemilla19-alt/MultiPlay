import XCTest
@testable import MultiPlay

/// Karaoke (letras sincronizadas) y pantallas que se pueden girar.
final class KaraokeTests: XCTestCase {
    func testReadsSyncedLyrics() {
        let lrc = """
        [ar:Prueba]
        [00:05.50] Primera línea
        [00:09.2]Segunda
        [00:12.345][01:02.00] Estribillo
        [00:20.00]
        """
        let lines = LyricsService.parseLRC(lrc)
        XCTAssertEqual(lines.map { Int(($0.time * 1000).rounded()) }, [5500, 9200, 12345, 20000, 62000],
                       "Ordenadas, con el estribillo repetido")
        XCTAssertEqual(lines.map(\.text), ["Primera línea", "Segunda", "Estribillo", "", "Estribillo"])
        XCTAssertEqual(lines.map(\.id), [0, 1, 2, 3, 4])

        let lyrics = Lyrics(lines: lines, synced: true)
        XCTAssertNil(lyrics.index(at: 3), "Antes de la primera línea no se ilumina nada")
        XCTAssertEqual(lyrics.index(at: 5.5), 0)
        XCTAssertEqual(lyrics.index(at: 11), 1)
        XCTAssertEqual(lyrics.index(at: 70), 4)
        XCTAssertEqual(lyrics.end(of: 0, duration: 200), 9.2, accuracy: 0.0001)
        XCTAssertEqual(lyrics.end(of: 4, duration: 200), 200, accuracy: 0.0001)
    }

    func testCleansYouTubeTitlesToFindTheLyrics() {
        XCTAssertEqual(LyricsService.cleanTitle("Blinding Lights (Official Video)"), "Blinding Lights")
        XCTAssertEqual(LyricsService.cleanTitle("La Bachata (Letra/Lyrics)"), "La Bachata")
        XCTAssertEqual(LyricsService.cleanTitle("Despacito ft. Daddy Yankee"), "Despacito")
        XCTAssertEqual(LyricsService.cleanTitle("Tusa [Official Music Video] (feat. Nicki Minaj)"), "Tusa")
        XCTAssertEqual(LyricsService.cleanTitle("Shakira || BZRP Music Sessions #53"), "Shakira || BZRP Music Sessions #53",
                       "No se toca lo que es parte del título")
        XCTAssertEqual(LyricsService.primaryArtist("Luis Fonsi & Daddy Yankee"), "Luis Fonsi")
        XCTAssertEqual(LyricsService.primaryArtist("LuisFonsiVEVO"), "LuisFonsi")
        XCTAssertEqual(LyricsService.primaryArtist("Karol G - Topic"), "Karol G")

        let queries = LyricsService.queries(title: "Luis Fonsi - Despacito (Official Video)", artist: "LuisFonsiVEVO")
        XCTAssertTrue(queries.contains { $0["track_name"] == "Despacito" && $0["artist_name"] == "Luis Fonsi" },
                      "Los vídeos «Artista - Canción» se separan")
    }

    func testPrefersSyncedLyricsWithASimilarLength() {
        typealias R = LyricsService.Record
        let records = [
            R(trackName: "A", artistName: "X", duration: 300, instrumental: false, plainLyrics: "uno", syncedLyrics: "[00:01.00]lejos"),
            R(trackName: "A", artistName: "X", duration: 201, instrumental: false, plainLyrics: "uno", syncedLyrics: "[00:01.00]cerca"),
            R(trackName: "A", artistName: "X", duration: 200, instrumental: false, plainLyrics: "solo texto", syncedLyrics: nil),
            R(trackName: "A", artistName: "X", duration: 200, instrumental: true, plainLyrics: nil, syncedLyrics: nil)
        ]
        let best = LyricsService.pick(records, duration: 200)
        XCTAssertEqual(best?.synced, true)
        XCTAssertEqual(best?.lines.first?.text, "cerca")
        let plain = LyricsService.pick([records[2]], duration: 200)
        XCTAssertEqual(plain?.synced, false)
        XCTAssertNil(LyricsService.pick([records[3]], duration: 200), "Las instrumentales no tienen letra")
    }

    func testFindsRealSyncedLyrics() async throws {
        let lyrics = try await LyricsService.lyrics(title: "Despacito", artist: "Luis Fonsi & Daddy Yankee", duration: 229)
        // No se imprime la letra: solo cuántas líneas y si está sincronizada.
        print("[T] karaoke: \(lyrics?.lines.count ?? 0) líneas, sincronizada: \(lyrics?.synced ?? false)")
        XCTAssertEqual(lyrics?.synced, true)
        XCTAssertGreaterThan(lyrics?.lines.count ?? 0, 20)
    }

    func testSmoothPositionBetweenPlayerUpdates() {
        let player = YouTubePlayer.shared
        player.seek(to: 42)
        XCTAssertEqual(player.position(), 42, accuracy: player.isPlaying ? 1.3 : 0.01,
                       "Entre avisos del reproductor se calcula, sin saltos de más de un segundo")
    }

    func testOnlySomeScreensRotate() {
        XCTAssertEqual(OrientationLock.mask, .portrait, "La app va en vertical")
        OrientationLock.allowLandscape(true)
        OrientationLock.allowLandscape(true)    // Cover Flow y el casete encima
        XCTAssertEqual(OrientationLock.mask, .allButUpsideDown)
        OrientationLock.allowLandscape(false)
        XCTAssertEqual(OrientationLock.mask, .allButUpsideDown, "Sigue abierta una pantalla que gira")
        OrientationLock.allowLandscape(false)
        XCTAssertEqual(OrientationLock.mask, .portrait)
    }
}
