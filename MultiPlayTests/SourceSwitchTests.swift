import XCTest
@testable import MultiPlay

/// Casos de uso al cambiar de fuente (YouTube ↔ canción del iPhone/enlace).
///
/// La página de YouTube manda un informe cada medio segundo. Estas pruebas le dan a
/// `YouTubeController.receive` informes como los que llegan en el iPhone real y
/// comprueban que la canción elegida sigue al mando y no la "secuestra" YouTube.
final class SourceSwitchTests: XCTestCase {
    private let youtubeSong = MediaItem(kind: .youtube, ref: "dQw4w9WgXcQ", title: "Canción de YouTube",
                                        artist: "Artista", duration: 212)
    /// Sustituye a una canción del iPhone: también la reproduce el motor nativo (AVPlayer).
    private let nativeSong = MediaItem(kind: .url, ref: "https://example.com/cancion.mp3",
                                       title: "Canción guardada", artist: "Artista", duration: 180)

    private var player: Player { .shared }
    private var youtube: YouTubeController { .shared }
    private var router: AudioRouter { .shared }

    override class func setUp() {
        super.setUp()
        // Deja que terminen las tareas del arranque de la app (bloqueador, precarga…).
        RunLoop.main.run(until: Date().addingTimeInterval(2))
    }

    override func setUp() {
        super.setUp()
        youtube.stopBackend()
        router.activate(.player)
        player.pause()
        youtube.receive(report(playing: false, vid: ""))
    }

    override func tearDown() {
        youtube.stopBackend()
        router.activate(.player)
        super.tearDown()
    }

    // MARK: - Informe falso de la página

    private func report(playing: Bool, vid: String, muted: Bool = false, ad: Bool = false,
                        touchedNow: Bool = false) -> [String: Any] {
        let now = Date().timeIntervalSince1970 * 1000
        return [
            "title": "Vídeo en la página", "artist": "Canal", "artwork": "",
            "currentTime": 12.0, "duration": 200.0,
            "paused": !playing, "ended": false, "vid": vid, "error": "",
            "ad": ad, "hold": false, "muted": muted,
            "gesture": touchedNow, "gestureAt": touchedNow ? now + 5 : 0.0,
            "eqSilent": false, "blocked": 0
        ]
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    // MARK: - YouTube (reproductor) → canción del iPhone

    /// El fallo del usuario: llega un informe atrasado de "sigo sonando" justo después del cambio.
    func testYouTubeToLocal_staleReportDoesNotStealPlayback() {
        player.play([youtubeSong], from: "Prueba")
        XCTAssertEqual(youtube.nativeID, youtubeSong.ref)

        player.play([nativeSong], from: "Prueba")
        XCTAssertNil(youtube.nativeID, "YouTube debe soltar la canción")
        XCTAssertEqual(NativeEngine.shared.loadedID, nativeSong.id)

        youtube.receive(report(playing: true, vid: youtubeSong.ref))

        XCTAssertEqual(router.active, .player, "La canción del iPhone debe seguir al mando")
        XCTAssertEqual(player.current?.id, nativeSong.id)
        XCTAssertEqual(NativeEngine.shared.loadedID, nativeSong.id)
    }

    /// YouTube vuelve a sonar solo (anuncio, reproducción automática…) tras haberse pausado.
    func testYouTubeToLocal_pageRestartsByItself() {
        player.play([youtubeSong], from: "Prueba")
        player.play([nativeSong], from: "Prueba")
        youtube.receive(report(playing: false, vid: youtubeSong.ref))
        youtube.receive(report(playing: true, vid: youtubeSong.ref))
        XCTAssertEqual(router.active, .player)
    }

    /// El saltador de anuncios reanuda el vídeo durante un anuncio.
    func testYouTubeToLocal_adDoesNotStealPlayback() {
        player.play([youtubeSong], from: "Prueba")
        player.play([nativeSong], from: "Prueba")
        youtube.receive(report(playing: true, vid: youtubeSong.ref, muted: true, ad: true))
        XCTAssertEqual(router.active, .player)
    }

    // MARK: - Pestaña YouTube (navegador) → canción del iPhone

    func testBrowserToLocal_staysOnLocal() {
        youtube.receive(report(playing: true, vid: "abcdefghijk", touchedNow: true))
        XCTAssertEqual(router.active, .browser, "Tocar un vídeo en la página lo pone al mando")

        player.play([nativeSong], from: "Prueba")
        XCTAssertEqual(router.active, .player)

        youtube.receive(report(playing: false, vid: "abcdefghijk"))
        youtube.receive(report(playing: true, vid: "abcdefghijk"))
        XCTAssertEqual(router.active, .player, "La página no debe volver a quitar el audio sin que el usuario la toque")
    }

    /// Vídeo abierto desde favoritos (o CarPlay) que aún está cargando cuando se elige otra canción.
    func testBrowserAutoplayStillLoading_thenLocal() {
        youtube.load(urlString: "about:blank", autoplay: true)
        waitUntil { router.active == .browser }
        XCTAssertEqual(router.active, .browser)

        player.play([nativeSong], from: "Prueba")
        XCTAssertEqual(router.active, .player)

        // La página termina de cargar y arranca el vídeo por su cuenta.
        youtube.receive(report(playing: true, vid: "abcdefghijk"))
        XCTAssertEqual(router.active, .player)
    }

    // MARK: - Mientras suena el iPhone

    /// Las vistas previas silenciadas de la portada de YouTube no deben pausar la música.
    func testMutedPreviewWhileBrowsing_keepsLocalPlaying() {
        player.play([nativeSong], from: "Prueba")
        youtube.receive(report(playing: true, vid: "abcdefghijk", muted: true, touchedNow: true))
        XCTAssertEqual(router.active, .player)
    }

    /// Si el usuario sí elige un vídeo en la pestaña YouTube, el navegador pasa a mandar.
    func testUserPlaysVideoInBrowser_takesOver() {
        player.play([nativeSong], from: "Prueba")
        youtube.receive(report(playing: true, vid: "abcdefghijk", touchedNow: true))
        XCTAssertEqual(router.active, .browser)
        XCTAssertFalse(player.isPlaying)
    }

    // MARK: - Canción del iPhone → YouTube y vuelta

    func testLocalToYouTube_andBack() {
        player.play([nativeSong], from: "Prueba")
        player.play([youtubeSong], from: "Prueba")
        XCTAssertEqual(router.active, .player)
        XCTAssertEqual(youtube.nativeID, youtubeSong.ref)
        XCTAssertNil(NativeEngine.shared.loadedID, "El motor nativo debe pararse")

        youtube.receive(report(playing: true, vid: youtubeSong.ref))
        XCTAssertTrue(player.isPlaying, "El informe de YouTube marca la canción como sonando")

        player.play([nativeSong], from: "Prueba")
        youtube.receive(report(playing: true, vid: youtubeSong.ref))
        XCTAssertEqual(router.active, .player)
        XCTAssertEqual(player.current?.id, nativeSong.id)
    }

    /// Cola mezclada: al pasar a la siguiente (de YouTube a la del iPhone) no se queda pegada.
    func testMixedQueue_nextFromYouTubeToLocal() {
        player.play([youtubeSong, nativeSong], from: "Prueba")
        youtube.receive(report(playing: true, vid: youtubeSong.ref))
        player.next()
        XCTAssertEqual(player.current?.id, nativeSong.id)
        youtube.receive(report(playing: true, vid: youtubeSong.ref))
        XCTAssertEqual(router.active, .player)
        XCTAssertEqual(NativeEngine.shared.loadedID, nativeSong.id)
    }
}
