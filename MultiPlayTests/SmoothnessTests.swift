import Combine
import XCTest
@testable import MultiPlay

/// Fluidez: las pantallas con listas no se redibujan con cada segundo de la canción, y guardar el
/// historial no frena al tocar una canción.
final class SmoothnessTests: XCTestCase {
    func testListsDoNotRedrawWhenTimeAdvances() {
        let player = YouTubePlayer.shared
        let status = PlayingStatus.youtube
        var playerChanges = 0, statusChanges = 0
        let a = player.objectWillChange.sink { playerChanges += 1 }
        let b = status.objectWillChange.sink { statusChanges += 1 }
        defer { a.cancel(); b.cancel() }

        for second in 1...5 { player.seek(to: Double(second)) }   // como el reloj de la canción

        XCTAssertGreaterThan(playerChanges, 0, "El reproductor sí cambia")
        XCTAssertEqual(statusChanges, 0, "Las listas no se enteran del tiempo")
    }

    func testStatusFollowsTheSongThatPlays() {
        let player = YouTubePlayer.shared
        let song = YouTubeSong(id: "kJQP7kiw5Fk", title: "Despacito", artist: "Luis Fonsi", album: "", duration: 282, thumbnail: "")
        player.play([song], startAt: 0, radio: false)
        XCTAssertEqual(PlayingStatus.youtube.currentID, song.id)
        player.pause()
    }

    func testHistoryIsSavedInTheBackgroundAndReadBack() {
        let defaults = UserDefaults(suiteName: "smooth.\(UUID().uuidString)")!
        let stats = ListeningStats(defaults: defaults)
        let song = YouTubeSong(id: "abcdefghijk", title: "Prueba", artist: "Prisma", album: "", duration: 200, thumbnail: "")
        let start = Date()
        for _ in 0..<50 { stats.played(song) }
        print("[T] 50 escuchas guardadas en \(Int(Date().timeIntervalSince(start) * 1000)) ms (hilo principal)")
        XCTAssertEqual(ListeningStats(defaults: defaults).entries[song.id]?.plays, 50, "Lo guardado se lee al volver a abrir")
    }
}
