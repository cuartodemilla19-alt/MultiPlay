import XCTest
@testable import MultiPlay

/// Motor rápido de YouTube: a quién va cada canción y qué hace la app con lo que avisa el reproductor.
/// (Sin internet: se simulan los avisos del reproductor.)
final class YouTubeEngineTests: XCTestCase {
    private let a = MediaItem(kind: .youtube, ref: "dQw4w9WgXcQ", title: "Primera", artist: "A", duration: 200)
    private let b = MediaItem(kind: .youtube, ref: "kJQP7kiw5Fk", title: "Segunda", artist: "B", duration: 230)
    private var player: Player { .shared }
    private var engine: YouTubeEngine { .shared }

    override func setUp() {
        super.setUp()
        YouTubeEngine.forceEnabled = true
        engine.forgetWebOnly()
        YouTubeController.shared.stopBackend()
        AudioRouter.shared.activate(.player)
        player.pause()
    }

    override func tearDown() {
        player.pause()
        engine.stop()
        engine.forgetWebOnly()
        YouTubeController.shared.stopBackend()
        YouTubeEngine.forceEnabled = nil
        super.tearDown()
    }

    private func state(_ item: MediaItem, _ s: Int, t: Double = 3) -> [String: Any] {
        ["ev": "state", "id": item.ref, "s": s, "t": t, "d": 200.0]
    }

    func testSong_goesToFastEngine() {
        player.play([a], from: "Prueba")
        XCTAssertTrue(YouTubeBackend.engineActive, "La canción la toca el motor rápido")
        XCTAssertEqual(engine.item?.ref, a.ref)
        XCTAssertNil(YouTubeController.shared.nativeID, "La web de YouTube no se usa")
    }

    func testPlayingAndPausedReports_updateThePlayer() {
        player.play([a], from: "Prueba")
        engine.receive(state(a, 1, t: 5))
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.elapsed, 5, accuracy: 0.3)
        XCTAssertTrue(YouTubeBackend.isAudible)
        engine.receive(state(a, 2))
        XCTAssertFalse(player.isPlaying)
    }

    func testOldSongReports_areIgnored() {
        player.play([a, b], startAt: 1, from: "Prueba")
        engine.receive(state(a, 1))   // aviso atrasado de la canción anterior
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.current?.ref, b.ref)
    }

    func testEmbedNotAllowed_fallsBackToWeb() {
        player.play([a], from: "Prueba")
        engine.receive(state(a, 1))   // el motor ya demostró que funciona
        engine.receive(["ev": "error", "id": a.ref, "code": 150])
        XCTAssertFalse(YouTubeBackend.engineActive)
        XCTAssertEqual(YouTubeController.shared.nativeID, a.ref, "Sigue sonando por la web de YouTube")
        XCTAssertEqual(player.current?.ref, a.ref)
        XCTAssertFalse(player.isError, "No se muestra error: solo cambia de camino")
        // La próxima vez va directa a la web.
        player.play([b, a], startAt: 1, from: "Prueba")
        XCTAssertEqual(YouTubeController.shared.nativeID, a.ref)
    }

    /// Sin nada sonado aún, el 150 también cuenta como rechazo del reproductor.
    func testFirst150_triesAnotherVariant() {
        player.play([a], from: "Prueba")
        engine.receive(["ev": "error", "id": a.ref, "code": 150])
        XCTAssertTrue(YouTubeBackend.engineActive)
        XCTAssertEqual(engine.variant, .youtubeHost)
    }

    /// YouTube rechaza cómo se presenta el reproductor (152): se prueba otra forma sin salir del motor,
    /// y solo si fallan todas se usa la web.
    func testPlayerConfigRejected_triesOtherVariantsThenWeb() {
        player.play([a], from: "Prueba")
        XCTAssertEqual(engine.variant, .appIdentity)
        engine.receive(["ev": "error", "id": a.ref, "code": 152])
        XCTAssertTrue(YouTubeBackend.engineActive, "Sigue en el motor rápido")
        XCTAssertEqual(engine.variant, .youtubeHost)
        engine.receive(["ev": "error", "id": a.ref, "code": 152])
        XCTAssertEqual(engine.variant, .noCookie)
        engine.receive(["ev": "error", "id": a.ref, "code": 153])
        XCTAssertFalse(YouTubeBackend.engineActive)
        XCTAssertEqual(YouTubeController.shared.nativeID, a.ref, "Al final suena por la web")
        XCTAssertFalse(player.isError)
    }

    func testUnavailableVideo_showsError() {
        player.play([a], from: "Prueba")
        engine.receive(["ev": "error", "id": a.ref, "code": 100])
        XCTAssertTrue(player.isError)
        XCTAssertTrue((player.notice ?? "").contains("no está disponible"))
    }

    /// Fin de canción o Siguiente en la pantalla bloqueada: el reproductor ya puso la siguiente y la app la sigue.
    func testPageAdvanced_appFollowsWithoutReloading() {
        player.play([a, b], from: "Prueba")
        engine.receive(["ev": "remote", "action": "nexttrack", "handled": b.ref, "auto": true])
        XCTAssertEqual(player.current?.ref, b.ref, "La cola de la app pasa a la segunda")
        XCTAssertEqual(engine.item?.ref, b.ref, "El motor adopta la canción que ya está sonando")
        engine.receive(state(b, 1))
        XCTAssertTrue(player.isPlaying)
    }

    func testRemotePause_pausesApp() {
        player.play([a], from: "Prueba")
        engine.receive(state(a, 1))
        engine.receive(["ev": "remote", "action": "pause"])
        XCTAssertFalse(player.wantsToPlay)
    }

    func testEngineOff_usesWeb() {
        YouTubeEngine.forceEnabled = false
        player.play([a], from: "Prueba")
        XCTAssertFalse(YouTubeBackend.engineActive)
        XCTAssertEqual(YouTubeController.shared.nativeID, a.ref)
    }

    func testSwitchToLocalSong_stopsEngine() {
        player.play([a], from: "Prueba")
        let radio = MediaItem(kind: .url, ref: "https://example.com/a.mp3", title: "Radio", artist: "", duration: 0)
        player.play([radio], from: "Prueba")
        XCTAssertFalse(YouTubeBackend.engineActive, "Al poner otra fuente el motor se calla")
    }
}
