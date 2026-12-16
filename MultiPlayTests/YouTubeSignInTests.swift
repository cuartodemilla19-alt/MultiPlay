import XCTest
@testable import MultiPlay

/// Lo que pasaba en el iPhone: YouTube mostraba "Inicia sesión para confirmar que no eres un bot",
/// el vídeo quedaba "sin pausa" en 0:00 y la app creía que sonaba (sin avisar de nada).
final class YouTubeSignInTests: XCTestCase {
    private let song = MediaItem(kind: .youtube, ref: "dQw4w9WgXcQ", title: "Canción", artist: "A", duration: 200)
    private let other = MediaItem(kind: .youtube, ref: "kJQP7kiw5Fk", title: "Otra", artist: "B", duration: 230)
    private var player: Player { .shared }
    private var youtube: YouTubeController { .shared }

    override class func setUp() {
        super.setUp()
        RunLoop.main.run(until: Date().addingTimeInterval(2))
    }

    override func setUp() {
        super.setUp()
        // Sin páginas de otras pruebas sonando de verdad (sus informes se mezclarían con los simulados).
        YouTubeController.shared.webView.loadHTMLString("<!doctype html><html><body></body></html>",
                                                        baseURL: URL(string: "https://m.youtube.com/blank"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        youtube.stopBackend()
        AudioRouter.shared.activate(.player)
        player.pause()
    }

    override func tearDown() {
        // Un informe "sonando" de verdad deja el aviso de cuenta resuelto para las demás pruebas.
        player.play([song], from: "Prueba")
        youtube.receive(report(vid: song.ref, paused: false, time: 12, error: ""))
        player.pause()
        youtube.stopBackend()
        super.tearDown()
    }

    private func report(vid: String, paused: Bool, stalled: Bool = false, time: Double, error: String) -> [String: Any] {
        [
            "title": "Vídeo", "artist": "Canal", "artwork": "",
            "currentTime": time, "duration": 200.0,
            "paused": paused, "stalled": stalled, "ended": false, "vid": vid, "error": error,
            "ad": false, "hold": false, "muted": false,
            "gesture": false, "gestureAt": 0.0, "eqSilent": false, "blocked": 0
        ]
    }

    private func spin(_ s: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    func testStalledAtZero_isNotPlaying() {
        player.play([song], from: "Prueba")
        youtube.receive(report(vid: song.ref, paused: false, stalled: true, time: 0, error: ""))
        XCTAssertFalse(player.isPlaying, "Clavado en 0:00 sin datos no es 'sonando'")
        XCTAssertFalse(youtube.pageIsPlaying)
        XCTAssertTrue(player.wantsToPlay, "Sigue intentando cargar")
    }

    func testBotCheck_showsSignInAndDoesNotSkipSongs() {
        player.play([song, other], from: "Prueba")
        youtube.receive(report(vid: song.ref, paused: false, stalled: true, time: 0,
                               error: "Sign in to confirm you’re not a bot"))
        XCTAssertTrue(youtube.needsSignIn, "Se ofrece iniciar sesión")
        XCTAssertTrue(player.isError)
        XCTAssertTrue((player.notice ?? "").contains("iniciar sesión"), "Aviso claro: \(player.notice ?? "-")")
        XCTAssertFalse(player.isPlaying)
        spin(2.2)
        XCTAssertEqual(player.current?.id, song.id, "No salta de canción en canción: fallarían todas")
    }

    func testRealPlaybackAfterSignIn_clearsNotice() {
        player.play([song], from: "Prueba")
        youtube.receive(report(vid: song.ref, paused: false, stalled: true, time: 0,
                               error: "Inicia sesión para confirmar que no eres un bot"))
        XCTAssertTrue(youtube.needsSignIn)
        player.play([other], from: "Prueba")
        youtube.receive(report(vid: other.ref, paused: false, time: 3, error: ""))
        XCTAssertTrue(player.isPlaying)
        XCTAssertFalse(youtube.needsSignIn, "Al sonar de verdad desaparece el aviso")
    }

    /// Otros errores no se confunden con el de la cuenta (y siguen pasando a la siguiente canción).
    func testOtherErrors_areNotSignIn() {
        player.play([song, other], from: "Prueba")
        youtube.receive(report(vid: song.ref, paused: true, time: 0, error: "Video unavailable"))
        XCTAssertFalse(youtube.needsSignIn)
        XCTAssertTrue(player.isError)
        XCTAssertTrue((player.notice ?? "").contains("no está disponible"), "Aviso: \(player.notice ?? "-")")
        XCTAssertFalse(YouTubeController.isBotCheck("Video unavailable"))
        XCTAssertTrue(YouTubeController.isBotCheck("Sign in to confirm you’re not a bot"))
    }
}
