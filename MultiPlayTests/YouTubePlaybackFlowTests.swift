import XCTest
@testable import MultiPlay

/// Uso normal con canciones de YouTube, con sonido de verdad: tocar una canción, pausa,
/// reanudar, siguiente, anterior y la barra, en modo Canción y en modo Vídeo.
///
/// La página imita al reproductor de YouTube (movie_player) y suena con un tono real en el
/// WebKit del simulador, así que la app solo cree que suena si de verdad suena.
final class YouTubePlaybackFlowTests: XCTestCase {
    private let songA = MediaItem(kind: .youtube, ref: "dQw4w9WgXcQ", title: "Primera", artist: "Artista", duration: 60)
    private let songB = MediaItem(kind: .youtube, ref: "kJQP7kiw5Fk", title: "Segunda", artist: "Artista", duration: 60)

    private var player: Player { .shared }
    private var youtube: YouTubeController { .shared }
    private var savedVideoMode = false
    private var savedRepeat: RepeatMode = .off
    private var savedShuffle = false

    override class func setUp() {
        super.setUp()
        RunLoop.main.run(until: Date().addingTimeInterval(2))
    }

    override func setUp() {
        super.setUp()
        savedVideoMode = player.videoMode
        savedRepeat = player.repeatMode
        savedShuffle = player.shuffle
        player.repeatMode = .off
        if player.shuffle { player.shuffle = false }
        youtube.stopBackend()
        AudioRouter.shared.activate(.player)
        player.pause()
    }

    override func tearDown() {
        player.pause()
        youtube.stopBackend()
        player.repeatMode = savedRepeat
        if player.shuffle != savedShuffle { player.shuffle = savedShuffle }
        if player.videoMode != savedVideoMode { player.videoMode = savedVideoMode }
        super.tearDown()
    }

    // MARK: - Tocar una canción

    /// Modo Canción (el de serie): la canción tiene que sonar.
    func testSongMode_tappedSongPlays() {
        player.videoMode = false
        XCTAssertTrue(loadPage(), "No cargó la página de prueba")
        player.play([songA, songB], from: "Buscar")
        assertPlaying("modo Canción")
    }

    func testVideoMode_tappedSongPlays() {
        player.videoMode = true
        XCTAssertTrue(loadPage(), "No cargó la página de prueba")
        player.play([songA, songB], from: "Buscar")
        assertPlaying("modo Vídeo")
    }

    /// Cambiar de Canción a Vídeo y al revés mientras suena no la para.
    func testSwitchingSongVideo_keepsPlaying() {
        player.videoMode = true
        XCTAssertTrue(loadPage(), "No cargó la página de prueba")
        player.play([songA, songB], from: "Buscar")
        assertPlaying("antes de cambiar")
        player.videoMode = false
        spin(2)
        assertPlaying("tras pasar a Canción")
        player.videoMode = true
        spin(2)
        assertPlaying("tras volver a Vídeo")
    }

    // MARK: - Controles

    func testPausePlayNextPreviousSeek() {
        player.videoMode = false
        XCTAssertTrue(loadPage(), "No cargó la página de prueba")
        player.play([songA, songB], from: "Buscar")
        assertPlaying("al empezar")

        player.pause()
        waitUntil(5) { (self.page()["paused"] as? Bool) == true && !self.player.isPlaying }
        XCTAssertEqual(page()["paused"] as? Bool, true, "Pausa: la página debe parar")
        XCTAssertFalse(player.isPlaying, "Pausa: la app debe mostrar pausa")

        player.resume()
        assertPlaying("al reanudar")

        player.next()
        waitUntil(10) { self.player.current?.ref == self.songB.ref && (self.page()["id"] as? String) == self.songB.ref }
        XCTAssertEqual(page()["id"] as? String, songB.ref, "Siguiente: la página pone la segunda")
        assertPlaying("tras Siguiente")

        player.seek(to: 20)
        waitUntil(5) { abs(((self.page()["t"] as? NSNumber)?.doubleValue ?? 0) - 20) < 3 }
        XCTAssertEqual((page()["t"] as? NSNumber)?.doubleValue ?? 0, 20, accuracy: 3, "La barra mueve la canción")

        player.previous()   // a más de 4 s: vuelve al principio
        waitUntil(5) { ((self.page()["t"] as? NSNumber)?.doubleValue ?? 99) < 4 }
        XCTAssertLessThan((page()["t"] as? NSNumber)?.doubleValue ?? 99, 4, "Anterior a mitad: vuelve al principio")
        player.previous()   // al principio: la canción anterior
        waitUntil(10) { self.player.current?.ref == self.songA.ref && (self.page()["id"] as? String) == self.songA.ref }
        XCTAssertEqual(page()["id"] as? String, songA.ref, "Anterior: la página vuelve a la primera")
        assertPlaying("tras Anterior")
    }

    // MARK: - Ayudas

    private func assertPlaying(_ when: String, file: StaticString = #filePath, line: UInt = #line) {
        waitUntil(12) { self.player.isPlaying && (self.page()["paused"] as? Bool) == false }
        let p = page()
        XCTAssertEqual(p["paused"] as? Bool, false,
                       "La página debe estar sonando (\(when)). Estado: \(p) · \(youtube.debugSummary)",
                       file: file, line: line)
        XCTAssertTrue(player.isPlaying, "La app debe mostrar que suena (\(when))", file: file, line: line)
        let t0 = (p["t"] as? NSNumber)?.doubleValue ?? 0
        spin(1.2)
        let t1 = (page()["t"] as? NSNumber)?.doubleValue ?? 0
        XCTAssertGreaterThan(t1, t0 + 0.4, "El tiempo debe avanzar (\(when))", file: file, line: line)
    }

    private func page() -> [String: Any] {
        let r = js("""
        (function(){var v=document.querySelector('video');var p=document.getElementById('movie_player');
        var id='';try{id=p.getVideoData().video_id;}catch(e){}
        return {paused: v ? v.paused : true, t: v ? v.currentTime : -1, id: id,
                audio: document.documentElement.classList.contains('mp-audio'),
                opacity: v ? getComputedStyle(v).opacity : ''};})()
        """)
        return r as? [String: Any] ?? [:]
    }

    private func loadPage() -> Bool {
        youtube.webView.loadHTMLString(UITestHooks.fakeYouTubePage,
                                       baseURL: URL(string: "https://m.youtube.com/watch?v=\(songA.ref)"))
        var ready = false
        let end = Date().addingTimeInterval(10)
        while !ready && Date() < end {
            spin(0.1)
            ready = (js("window.__mpInstalled === true && !!document.getElementById('movie_player').loadVideoById") as? Bool) == true
        }
        spin(0.5)
        return ready
    }

    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { spin(0.1) }
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    @discardableResult
    private func js(_ source: String) -> Any? {
        var result: Any?
        var done = false
        youtube.webView.evaluateJavaScript(source) { value, _ in
            result = value
            done = true
        }
        let end = Date().addingTimeInterval(5)
        while !done && Date() < end { spin(0.02) }
        return result
    }
}
