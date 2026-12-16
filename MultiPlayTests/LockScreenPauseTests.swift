import AVFoundation
import XCTest
@testable import MultiPlay

/// Pausa con el teléfono bloqueado.
///
/// Con la pantalla bloqueada iOS pausa los vídeos web y la app los reanuda. Estas pruebas
/// comprueban que una pausa del usuario (pantalla bloqueada, auriculares, CarPlay) no se
/// confunde con esa pausa de iOS y no vuelve a sonar sola.
final class LockScreenPauseTests: XCTestCase {
    private let youtubeSong = MediaItem(kind: .youtube, ref: "dQw4w9WgXcQ", title: "Canción de YouTube",
                                        artist: "Artista", duration: 212)
    private let otherSong = MediaItem(kind: .youtube, ref: "kJQP7kiw5Fk", title: "Otra canción",
                                      artist: "Artista", duration: 230)

    private var player: Player { .shared }
    private var youtube: YouTubeController { .shared }
    private var router: AudioRouter { .shared }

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
        router.activate(.player)
        player.pause()
    }

    override func tearDown() {
        youtube.stopBackend()
        router.activate(.player)
        super.tearDown()
    }

    // MARK: - Ayudas

    private func report(playing: Bool, vid: String) -> [String: Any] {
        [
            "title": "Vídeo", "artist": "Canal", "artwork": "",
            "currentTime": 30.0, "duration": 200.0,
            "paused": !playing, "ended": false, "vid": vid, "error": "",
            "ad": false, "hold": false, "muted": false,
            "gesture": false, "gestureAt": 0.0, "eqSilent": false, "blocked": 0
        ]
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Canción de YouTube sonando en el reproductor de la app.
    private func startYouTubeSong(_ items: [MediaItem]? = nil) {
        player.play(items ?? [youtubeSong], from: "Prueba")
        youtube.receive(report(playing: true, vid: youtubeSong.ref))
        XCTAssertTrue(player.isPlaying, "La canción de YouTube debería estar sonando")
    }

    private func interruption(_ type: AVAudioSession.InterruptionType, shouldResume: Bool = false) {
        var info: [String: Any] = [AVAudioSessionInterruptionTypeKey: type.rawValue]
        if type == .ended {
            info[AVAudioSessionInterruptionOptionKey] = shouldResume
                ? AVAudioSession.InterruptionOptions.shouldResume.rawValue : UInt(0)
        }
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification,
                                        object: AVAudioSession.sharedInstance(), userInfo: info)
        spin(0.3)
    }

    // MARK: - Botones que iOS entrega a la página (WebKit)

    /// El fallo del usuario: pausa en la pantalla bloqueada → la recibe la página → debe pausar la app.
    func testLockScreenPauseDeliveredToPage_pausesSong() {
        startYouTubeSong()
        youtube.receive(["remote": "pause"])
        XCTAssertFalse(player.isPlaying, "La pausa de la pantalla bloqueada debe pausar la canción")
        XCTAssertFalse(player.wantsToPlay)

        // La página informa de que está en pausa: debe seguir en pausa.
        youtube.receive(report(playing: false, vid: youtubeSong.ref))
        XCTAssertFalse(player.isPlaying)
    }

    func testLockScreenPlayDeliveredToPage_resumesSong() {
        startYouTubeSong()
        youtube.receive(["remote": "pause"])
        youtube.receive(report(playing: false, vid: youtubeSong.ref))
        youtube.receive(["remote": "play"])
        XCTAssertTrue(player.wantsToPlay, "Play en la pantalla bloqueada debe reanudar")
        XCTAssertTrue(player.isPlaying)
    }

    func testLockScreenNextDeliveredToPage_advancesQueue() {
        startYouTubeSong([youtubeSong, otherSong])
        youtube.receive(["remote": "nexttrack"])
        XCTAssertEqual(player.current?.id, otherSong.id, "Siguiente en la pantalla bloqueada debe pasar de canción")
    }

    // MARK: - Interrupciones (llamada, Siri, aviso de navegación)

    func testInterruptionEnd_doesNotResumeWhatUserPaused() {
        startYouTubeSong()
        player.pause()
        interruption(.began)
        interruption(.ended, shouldResume: true)
        XCTAssertFalse(player.wantsToPlay, "Tras una llamada no debe sonar lo que el usuario había pausado")
        XCTAssertFalse(player.isPlaying)
    }

    func testInterruptionEnd_resumesWhatWasPlaying() {
        startYouTubeSong()
        interruption(.began)
        // Una llamada de verdad para el sonido: la página avisa de que está en pausa.
        youtube.receive(report(playing: false, vid: youtubeSong.ref))
        spin(0.6)
        XCTAssertFalse(player.isPlaying, "Durante la llamada la música se pausa")
        XCTAssertTrue(AudioRouter.shared.isInterrupted)
        interruption(.ended, shouldResume: true)
        XCTAssertTrue(player.wantsToPlay, "Tras la llamada vuelve a sonar")
    }

    /// Al salir de la app llega un aviso de interrupción que no para nada: no debe haber corte.
    func testFalseInterruption_whenLeavingApp_keepsPlaying() {
        startYouTubeSong()
        interruption(.began)
        youtube.receive(report(playing: true, vid: youtubeSong.ref))   // sigue sonando
        spin(0.6)
        XCTAssertTrue(player.wantsToPlay, "Un aviso falso no pausa la canción")
        XCTAssertTrue(player.isPlaying, "Sin silencio al salir de la app")
        XCTAssertFalse(AudioRouter.shared.isInterrupted)
        XCTAssertFalse(AudioRouter.shared.interruptionInProgress)
    }

    /// Aviso atrasado de cuando la app estaba suspendida: se ignora.
    func testStaleSuspendedInterruption_isIgnored() {
        startYouTubeSong()
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification,
                                        object: AVAudioSession.sharedInstance(),
                                        userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue,
                                                   AVAudioSessionInterruptionWasSuspendedKey: true])
        youtube.receive(report(playing: false, vid: youtubeSong.ref))
        youtube.receive(report(playing: true, vid: youtubeSong.ref))
        spin(1.0)
        XCTAssertTrue(player.wantsToPlay, "Un aviso antiguo no pausa la canción")
        XCTAssertFalse(AudioRouter.shared.interruptionInProgress)
    }

    // MARK: - Script de la página (WebKit real del simulador)

    /// Carga una página mínima con un vídeo y los scripts de la app.
    /// `play()` del vídeo se sustituye por un contador para saber si se intentó reanudar.
    private func loadTestPage() -> Bool {
        let html = "<!doctype html><html><body><video id=\"t\" playsinline></video></body></html>"
        youtube.webView.loadHTMLString(html, baseURL: URL(string: "https://m.youtube.com/mp-test"))
        var ready = false
        let end = Date().addingTimeInterval(10)
        while !ready && Date() < end {
            spin(0.1)
            ready = (js("window.__mpInstalled === true && !!document.getElementById('t')") as? Bool) == true
        }
        js("""
        (function(){var v=document.getElementById('t');window.__played=0;
        v.play=function(){window.__played++;return Promise.resolve();};
        window.__mpBackground=true;window.__mpWant=true;window.__mpUserPause=0;
        window.__mpLastGesture=0;window.__mpInterrupted=false;window.__mpHold=false;return true;})()
        """)
        return ready
    }

    @discardableResult
    private func js(_ source: String) -> Any? {
        var result: Any?
        var done = false
        youtube.webView.evaluateJavaScript(source) { value, _ in
            result = value
            done = true
        }
        waitUntil { done }
        return result
    }

    /// iOS pausa el vídeo al bloquear (sin que lo pida nadie): se reanuda.
    private func iosPausesVideo() -> Int {
        js("document.getElementById('t').dispatchEvent(new Event('pause'));true")
        spin(0.4)
        return js("window.__played") as? Int ?? -1
    }

    func testPage_resumesWhenIOSPausesOnLock() {
        XCTAssertTrue(loadTestPage(), "No cargó la página de prueba")
        XCTAssertEqual(iosPausesVideo(), 1, "Debe seguir sonando con la pantalla bloqueada")
    }

    func testPage_lockScreenPauseIsNotUndone() {
        XCTAssertTrue(loadTestPage(), "No cargó la página de prueba")
        // Lo que hace WebKit al pulsar pausa en la pantalla bloqueada: llama al controlador de la página.
        js("window.__mpRemote('pause');true")
        XCTAssertEqual(iosPausesVideo(), 0, "La pausa del usuario no debe deshacerse")
    }

    func testPage_appPauseIsNotUndoneLater() {
        XCTAssertTrue(loadTestPage(), "No cargó la página de prueba")
        // La app pausó hace 10 s (fuera de la antigua ventana de 3 s).
        js("window.__mpWant=false;window.__mpUserPause=Date.now()-10000;true")
        XCTAssertEqual(iosPausesVideo(), 0, "Una pausa antigua no debe reanudarse")
        js(YouTubeScripts.resumeIfPaused)
        spin(0.2)
        XCTAssertEqual(js("window.__played") as? Int, 0, "Los reintentos al bloquear no deben reanudar una pausa")
    }

    func testPage_doesNotResumeDuringCall() {
        XCTAssertTrue(loadTestPage(), "No cargó la página de prueba")
        js("window.__mpInterrupted=true;true")
        XCTAssertEqual(iosPausesVideo(), 0, "Durante una llamada no se reanuda")
    }
}
