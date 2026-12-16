import XCTest
@testable import MultiPlay

/// Siguiente, Anterior y la barra de la pantalla bloqueada con canciones de YouTube.
///
/// Con el iPhone bloqueado, iOS entrega esos botones a la página de YouTube, pero la app puede
/// estar dormida: si la página solo avisaba a la app, el cambio no se hacía en el momento y
/// llegaba tarde (al desbloquear "aparecía otra canción"). Ahora la página lo hace ella sola,
/// la app se pone al día sin saltar de más y las órdenes atrasadas se descartan.
final class LockScreenRemoteTests: XCTestCase {
    private let songA = MediaItem(kind: .youtube, ref: "dQw4w9WgXcQ", title: "Primera", artist: "Artista", duration: 200)
    private let songB = MediaItem(kind: .youtube, ref: "kJQP7kiw5Fk", title: "Segunda", artist: "Artista", duration: 230)
    private let songC = MediaItem(kind: .youtube, ref: "JGwWNGJdvx8", title: "Tercera", artist: "Artista", duration: 240)

    private var player: Player { .shared }
    private var youtube: YouTubeController { .shared }
    private var savedRepeat: RepeatMode = .off
    private var savedShuffle = false
    private var savedVideoMode = false

    override class func setUp() {
        super.setUp()
        RunLoop.main.run(until: Date().addingTimeInterval(2))
    }

    override func setUp() {
        super.setUp()
        savedRepeat = player.repeatMode
        savedShuffle = player.shuffle
        savedVideoMode = player.videoMode
        player.repeatMode = .off
        if player.shuffle { player.shuffle = false }
        youtube.stopBackend()
        AudioRouter.shared.activate(.player)
        player.pause()
        youtube.simulateBackgroundForTesting = true
    }

    override func tearDown() {
        youtube.simulateBackgroundForTesting = false
        player.pause()
        youtube.stopBackend()
        AudioRouter.shared.activate(.player)
        player.repeatMode = savedRepeat
        if player.shuffle != savedShuffle { player.shuffle = savedShuffle }
        if player.videoMode != savedVideoMode { player.videoMode = savedVideoMode }
        super.tearDown()
    }

    // MARK: - La página hace el cambio ella sola

    func testLockedNext_pageChangesSongItself() {
        XCTAssertTrue(loadFakeWatchPage(), "No cargó la página de prueba")
        player.play([songA, songB, songC], from: "Prueba")
        waitUntil { self.pageQueueNext() == self.songB.ref }
        XCTAssertEqual(pageQueueNext(), songB.ref, "La página debe saber cuál es la siguiente")

        js("window.__mpRemote('nexttrack'); true")
        waitUntil { self.player.current?.ref == self.songB.ref }
        XCTAssertEqual(js("window.__cur") as? String, songB.ref, "La página cambia de canción en la misma pulsación")
        XCTAssertEqual(player.current?.ref, songB.ref, "La app se pone al día")
        XCTAssertEqual(player.index, 1)
        waitUntil { self.pageQueueNext() == self.songC.ref }
        XCTAssertEqual(pageQueueNext(), songC.ref, "La página recibe la nueva siguiente")

        js("window.__mpRemote('nexttrack'); true")
        waitUntil { self.player.current?.ref == self.songC.ref }
        XCTAssertEqual(js("window.__cur") as? String, songC.ref)
        XCTAssertEqual(player.index, 2)
    }

    func testLockedPrevious_pageGoesBackItself() {
        XCTAssertTrue(loadFakeWatchPage(), "No cargó la página de prueba")
        player.play([songA, songB], startAt: 1, from: "Prueba")
        waitUntil { self.pageQueuePrev() == self.songA.ref }
        XCTAssertEqual(pageQueuePrev(), songA.ref)

        js("window.__mpRemote('previoustrack'); true")
        waitUntil { self.player.current?.ref == self.songA.ref }
        XCTAssertEqual(js("window.__cur") as? String, songA.ref)
        XCTAssertEqual(player.index, 0)
    }

    func testLockedSeek_pageMovesSongItself() {
        XCTAssertTrue(loadFakeWatchPage(), "No cargó la página de prueba")
        player.play([songA, songB], from: "Prueba")
        spin(0.5)
        // Se lee en la misma llamada: la página ya la movió antes de avisar a la app.
        let seek = js("window.__mpRemote('seekto', { seekTime: 95 }); window.__seek")
        XCTAssertEqual((seek as? NSNumber)?.doubleValue, 95, "La página mueve la canción en la misma pulsación")
        waitUntil { abs(self.player.elapsed - 95) < 0.5 }
        XCTAssertEqual(player.elapsed, 95, accuracy: 0.5)
        XCTAssertEqual(player.current?.ref, songA.ref)
    }

    // MARK: - Avisos atrasados o repetidos

    func testLateNextFromLockScreen_isIgnored() {
        player.play([songA, songB], from: "Prueba")
        youtube.receive(["remote": "nexttrack", "at": (Date().timeIntervalSince1970 - 30) * 1000])
        spin(0.3)
        XCTAssertEqual(player.current?.ref, songA.ref, "Una orden de hace 30 s no debe cambiar de canción")

        youtube.receive(["remote": "nexttrack", "at": Date().timeIntervalSince1970 * 1000])
        spin(0.3)
        XCTAssertEqual(player.current?.ref, songB.ref, "Una orden reciente sí")
    }

    func testRepeatedPageNotice_doesNotSkipTwice() {
        player.play([songA, songB, songC], from: "Prueba")
        let notice: [String: Any] = ["remote": "nexttrack", "handled": songB.ref,
                                     "at": Date().timeIntervalSince1970 * 1000]
        youtube.receive(notice)
        youtube.receive(notice)
        spin(0.3)
        XCTAssertEqual(player.current?.ref, songB.ref)
        XCTAssertEqual(player.index, 1, "El mismo aviso dos veces no salta dos canciones")
    }

    // MARK: - YouTube cambia de vídeo por su cuenta

    func testYouTubeAutoplayAtSongEnd_continuesAppQueue() {
        player.play([songA, songB], from: "Prueba")
        youtube.receive(report(playing: true, vid: songA.ref, time: 197, duration: 200))
        youtube.receive(report(playing: true, vid: "zzzzzzzzzz1", time: 1, duration: 300))
        spin(0.3)
        XCTAssertEqual(player.current?.ref, songB.ref, "Sigue la cola de la app, no el vídeo que eligió YouTube")
    }

    func testYouTubeAutoplayMidSong_doesNotChangeQueue() {
        player.play([songA, songB], from: "Prueba")
        youtube.receive(report(playing: true, vid: songA.ref, time: 60, duration: 200))
        youtube.receive(report(playing: true, vid: "zzzzzzzzzz1", time: 1, duration: 300))
        spin(0.3)
        XCTAssertEqual(player.current?.ref, songA.ref)
    }

    // MARK: - Canción | Vídeo

    func testSongVideoSwitch_marksYouTubePage() {
        XCTAssertTrue(loadFakeWatchPage(), "No cargó la página de prueba")
        player.videoMode = false
        spin(0.3)
        XCTAssertEqual(js("document.documentElement.classList.contains('mp-audio')") as? Bool, true,
                       "Modo Canción: la página muestra la carátula")
        player.videoMode = true
        spin(0.3)
        XCTAssertEqual(js("document.documentElement.classList.contains('mp-audio')") as? Bool, false,
                       "Modo Vídeo: el vídeo se ve")
    }

    func testBrowserMode_pageUsesYouTubeButtons() {
        XCTAssertTrue(loadFakeWatchPage(), "No cargó la página de prueba")
        AudioRouter.shared.activate(.browser)
        waitUntil { (self.js("window.__mpQueue && window.__mpQueue.app === false") as? Bool) == true }
        XCTAssertEqual(js("window.__mpQueue && window.__mpQueue.app === false") as? Bool, true)
    }

    // MARK: - Ayudas

    /// Página en /watch con un "movie_player" como el de YouTube (cambia de vídeo sin recargar).
    private func loadFakeWatchPage() -> Bool {
        let html = """
        <!doctype html><html><body><div id="movie_player"><video id="t" playsinline></video></div>
        <script>
        (function(){
          var v=document.getElementById('t'), p=document.getElementById('movie_player');
          window.__cur='\(songA.ref)'; window.__seek=-1;
          v.play=function(){return Promise.resolve();};
          p.getVideoData=function(){return {video_id:window.__cur};};
          p.loadVideoById=function(o){window.__cur=o.videoId;};
          p.cueVideoById=function(o){window.__cur=o.videoId;};
          p.playVideo=function(){};
          p.pauseVideo=function(){};
          p.seekTo=function(t){window.__seek=t;};
          p.isMuted=function(){return false;};
          p.unMute=function(){};
        })();
        </script></body></html>
        """
        youtube.webView.loadHTMLString(html, baseURL: URL(string: "https://m.youtube.com/watch?v=\(songA.ref)"))
        var ready = false
        let end = Date().addingTimeInterval(10)
        while !ready && Date() < end {
            spin(0.1)
            ready = (js("window.__mpInstalled === true && !!document.getElementById('movie_player').loadVideoById && typeof window.__mpRemote === 'function'") as? Bool) == true
        }
        spin(0.3)
        return ready
    }

    private func pageQueueNext() -> String? {
        js("window.__mpQueue && window.__mpQueue.next ? window.__mpQueue.next.id : ''") as? String
    }

    private func pageQueuePrev() -> String? {
        js("window.__mpQueue && window.__mpQueue.prev ? window.__mpQueue.prev.id : ''") as? String
    }

    private func report(playing: Bool, vid: String, time: Double, duration: Double) -> [String: Any] {
        [
            "title": "Vídeo", "artist": "Canal", "artwork": "",
            "currentTime": time, "duration": duration,
            "paused": !playing, "ended": false, "vid": vid, "error": "",
            "ad": false, "hold": false, "muted": false,
            "gesture": false, "gestureAt": 0.0, "eqSilent": false, "blocked": 0
        ]
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { spin(0.05) }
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
