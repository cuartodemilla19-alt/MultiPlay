import CarPlay
import MediaPlayer
import XCTest
@testable import MultiPlay

/// CarPlay: las listas se construyen, tocar una canción la reproduce y los botones de
/// "Ahora suena" (los mismos que la pantalla bloqueada) están activos.
/// (La pantalla de CarPlay no existe en los Mac de GitHub: se comprueba el código que la alimenta.)
final class CarPlayTests: XCTestCase {
    private let songA = MediaItem(kind: .youtube, ref: "dQw4w9WgXcQ", title: "Primera", artist: "Artista", duration: 200)
    private let songB = MediaItem(kind: .youtube, ref: "kJQP7kiw5Fk", title: "Segunda", artist: "", duration: 230)

    override func setUp() {
        super.setUp()
        YouTubeController.shared.stopBackend()
        AudioRouter.shared.activate(.player)
        Player.shared.pause()
    }

    override func tearDown() {
        Player.shared.pause()
        YouTubeController.shared.stopBackend()
        super.tearDown()
    }

    func testSongRows_showTitlesAndPlayOnTap() {
        let carPlay = CarPlaySceneDelegate()
        let rows = carPlay.rows([songA, songB], from: "CarPlay")
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].text, "Primera")
        XCTAssertEqual(rows[0].detailText, "Artista")
        XCTAssertEqual(rows[1].detailText, songB.kind.label, "Sin artista se muestra el origen")

        var done = false
        rows[1].handler?(rows[1]) { done = true }
        XCTAssertTrue(done, "CarPlay espera que se cierre la acción")
        XCTAssertEqual(Player.shared.current?.ref, songB.ref, "Tocar una canción en CarPlay la pone")
    }

    func testNowPlayingControls_areEnabled() {
        let c = MPRemoteCommandCenter.shared()
        XCTAssertTrue(c.nextTrackCommand.isEnabled, "Siguiente en CarPlay")
        XCTAssertTrue(c.previousTrackCommand.isEnabled, "Anterior en CarPlay")
        XCTAssertTrue(c.togglePlayPauseCommand.isEnabled, "Play/pausa en CarPlay")
        XCTAssertTrue(c.changePlaybackPositionCommand.isEnabled, "Barra en CarPlay")
    }

    func testRowsLimit_respectsCarPlayMaximum() {
        let many = (0..<120).map { i in
            MediaItem(kind: .youtube, ref: "dQw4w9WgXc\(i % 10)", title: "Canción \(i)", artist: "A", duration: 100)
        }
        let rows = CarPlaySceneDelegate().rows(many, from: "CarPlay")
        XCTAssertLessThanOrEqual(rows.count, min(CPListTemplate.maximumItemCount, 40))
        XCTAssertFalse(rows.isEmpty)
    }
}
