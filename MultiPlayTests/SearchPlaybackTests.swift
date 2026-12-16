import XCTest
@testable import MultiPlay

/// Buscar → tocar una canción: Buscar deja la primera canción precargada "en espera"
/// (en pausa y en silencio). Al tocar otra, esa precarga no debe dejar la canción muda.
///
/// Usa una página que imita al reproductor de YouTube (en el WebKit real del simulador).
final class SearchPlaybackTests: XCTestCase {
    private let first = MediaItem(kind: .youtube, ref: "dQw4w9WgXcQ", title: "Primera", artist: "Artista", duration: 200)
    private let third = MediaItem(kind: .youtube, ref: "kJQP7kiw5Fk", title: "Tercera", artist: "Artista", duration: 230)

    private var player: Player { .shared }
    private var youtube: YouTubeController { .shared }

    override class func setUp() {
        super.setUp()
        RunLoop.main.run(until: Date().addingTimeInterval(2))
    }

    override func setUp() {
        super.setUp()
        youtube.stopBackend()
        AudioRouter.shared.activate(.player)
        player.pause()
    }

    override func tearDown() {
        player.pause()
        youtube.stopBackend()
        super.tearDown()
    }

    // MARK: - Casos

    /// YouTube recuerda el silencio de la precarga y lo vuelve a poner al cargar la canción tocada:
    /// la app debe devolverle el sonido.
    func testTappedSongAfterPrewarm_isNotLeftMuted() {
        XCTAssertTrue(loadFakeWatchPage(), "No cargó la página de prueba")
        // Estado de la precarga de Buscar: en espera, en pausa y en silencio.
        js("window.__mpHold=true;var v=document.getElementById('t');v.muted=true;window.__ytStoredMuted=true;true")

        player.play([first, MediaItem(kind: .youtube, ref: "OPf0YbXqDm0", title: "Segunda", artist: "A"), third],
                    startAt: 2, from: "Búsqueda: éxitos del momento")
        waitUntil { (self.js("window.__cur") as? String) == self.third.ref }
        XCTAssertEqual(js("window.__cur") as? String, third.ref, "Debe cargarse la canción tocada")
        XCTAssertEqual(js("window.__mpHold") as? Bool, false, "La precarga deja de estar en espera")

        XCTAssertEqual(js("document.getElementById('t').muted") as? Bool, false,
                       "La canción tocada debe empezar con volumen")
        XCTAssertEqual(js("window.__ytStoredMuted") as? Bool, false, "También se quita el silencio del reproductor de YouTube")

        // Si YouTube vuelve a silenciarla por su cuenta y la página informa de que suena muda,
        // la app le devuelve el sonido.
        js("document.getElementById('t').muted=true;true")
        youtube.receive(report(playing: true, vid: third.ref, muted: true))
        waitUntil { (self.js("document.getElementById('t').muted") as? Bool) == false }
        XCTAssertEqual(js("document.getElementById('t').muted") as? Bool, false,
                       "La canción tocada debe sonar con volumen, no silenciada")
    }

    /// Un anuncio que empezó durante la precarga no debe dejar el vídeo silenciado al terminar.
    func testAdDuringPrewarm_doesNotLeaveSongMuted() {
        XCTAssertTrue(loadFakeWatchPage(), "No cargó la página de prueba")
        js("window.__mpHold=true;document.getElementById('t').muted=true;" +
           "document.getElementById('movie_player').classList.add('ad-showing');true")
        waitUntil { (self.js("document.getElementById('t').__mpAd") as? Bool) == true }
        XCTAssertEqual(js("document.getElementById('t').__mpAd") as? Bool, true, "La página debe detectar el anuncio")

        // Se toca la canción: deja de estar en espera y el anuncio termina.
        js("window.__mpHold=false;document.getElementById('movie_player').classList.remove('ad-showing');true")
        waitUntil { (self.js("document.getElementById('t').__mpAd") as? Bool) == false }
        XCTAssertEqual(js("document.getElementById('t').muted") as? Bool, false,
                       "Tras el anuncio la canción debe sonar con volumen")
    }

    /// Tras tocar una canción, la página deja de nacer "en espera" (si se recarga, debe seguir sonando).
    func testTapAfterPrewarm_pageNoLongerStartsOnHold() {
        youtube.webView.loadHTMLString("<html><body>inicio</body></html>", baseURL: URL(string: "https://m.youtube.com/"))
        waitUntil { !self.youtube.webView.isLoading }
        youtube.prewarm(videoID: first.ref, startAt: 0)
        waitUntil { self.youtube.debugSummary.contains("scriptsHold=true") }
        XCTAssertTrue(youtube.debugSummary.contains("scriptsHold=true"), "Buscar deja la canción precargada en espera")

        player.play([first, third], startAt: 1, from: "Búsqueda: éxitos del momento")
        XCTAssertTrue(youtube.debugSummary.contains("scriptsHold=false"),
                      "Tras tocar una canción la página ya no debe nacer en espera: \(youtube.debugSummary)")
    }

    /// Si el usuario silenció el vídeo tocando la página, la app no lo cambia.
    func testUserMute_isRespected() {
        XCTAssertTrue(loadFakeWatchPage(), "No cargó la página de prueba")
        player.play([third], from: "Búsqueda")
        waitUntil { (self.js("window.__cur") as? String) == self.third.ref }
        js("document.getElementById('t').muted=true;true")
        var r = report(playing: true, vid: third.ref, muted: true)
        r["gesture"] = true
        youtube.receive(r)
        spin(0.6)
        XCTAssertEqual(js("document.getElementById('t').muted") as? Bool, true, "El silencio del usuario se respeta")
    }

    // MARK: - Ayudas

    /// Página en /watch con un "movie_player" como el de YouTube (cambia de vídeo sin recargar).
    /// `loadVideoById` vuelve a aplicar el silencio que YouTube tenga guardado.
    private func loadFakeWatchPage() -> Bool {
        let html = """
        <!doctype html><html><body><div id="movie_player"><video id="t" playsinline></video></div>
        <script>
        (function(){
          var v=document.getElementById('t'), p=document.getElementById('movie_player');
          window.__cur='\(first.ref)'; window.__ytStoredMuted=false; window.__played=0;
          v.play=function(){window.__played++;return Promise.resolve();};
          p.getVideoData=function(){return {video_id:window.__cur};};
          p.loadVideoById=function(o){window.__cur=o.videoId;v.muted=!!window.__ytStoredMuted;v.play();};
          p.cueVideoById=function(o){window.__cur=o.videoId;};
          p.playVideo=function(){v.play();};
          p.pauseVideo=function(){};
          p.seekTo=function(){};
          p.isMuted=function(){return !!window.__ytStoredMuted;};
          p.unMute=function(){window.__ytStoredMuted=false;v.muted=false;};
        })();
        </script></body></html>
        """
        youtube.webView.loadHTMLString(html, baseURL: URL(string: "https://m.youtube.com/watch?v=\(first.ref)"))
        var ready = false
        let end = Date().addingTimeInterval(10)
        while !ready && Date() < end {
            spin(0.1)
            ready = (js("window.__mpInstalled === true && !!document.getElementById('movie_player').loadVideoById") as? Bool) == true
        }
        return ready
    }

    private func report(playing: Bool, vid: String, muted: Bool) -> [String: Any] {
        [
            "title": "Vídeo", "artist": "Canal", "artwork": "",
            "currentTime": 3.0, "duration": 200.0,
            "paused": !playing, "ended": false, "vid": vid, "error": "",
            "ad": false, "hold": false, "muted": muted,
            "gesture": false, "gestureAt": 0.0, "eqSilent": false, "blocked": 0
        ]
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
        while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return result
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { spin(0.1) }
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }
}
