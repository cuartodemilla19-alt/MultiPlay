import WebKit
import XCTest
@testable import MultiPlay

/// Recoge los mensajes que la página envía a la app.
private final class Recorder: NSObject, WKScriptMessageHandler {
    var messages: [[String: Any]] = []
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] { messages.append(body) }
    }
    func count(_ event: String, id: String? = nil) -> Int {
        messages.filter { $0["ev"] as? String == event && (id == nil || $0["id"] as? String == id) }.count
    }
}

/// Reproductor de YouTube de mentira (misma interfaz que el de verdad), para probar player.js
/// en el WebKit real de iOS sin internet.
private let fakePlayer = """
(function () {
  var p = document.createElement('div'); p.id = 'movie_player';
  var v = document.createElement('video'); p.appendChild(v); document.body.appendChild(p);
  var paused = true, ended = false;
  Object.defineProperty(v, 'paused', { get: function () { return paused; } });
  Object.defineProperty(v, 'ended', { get: function () { return ended; } });
  v.play = function () { if (!paused) return Promise.resolve(); paused = false; ended = false; v.dispatchEvent(new Event('play')); return Promise.resolve(); };
  v.pause = function () { if (paused) return; paused = true; v.dispatchEvent(new Event('pause')); };
  window.fake = { state: -1, id: null, t: 0, d: 200, loads: [], seeks: [], response: { playabilityStatus: { status: 'OK' } } };
  p.loadVideoById = function (o) {
    fake.loads.push(o.videoId); fake.id = o.videoId; fake.state = 3; fake.t = 0; ended = false;
    setTimeout(function () { fake.state = 1; v.play(); }, 200);
  };
  p.playVideo = function () { fake.state = 1; v.play(); };
  p.pauseVideo = function () { fake.state = 2; v.pause(); };
  p.seekTo = function (t) { fake.t = t; fake.seeks.push(t); };
  p.getPlayerState = function () { return fake.state; };
  p.getCurrentTime = function () { return fake.t; };
  p.getDuration = function () { return fake.d; };
  p.getVideoData = function () { return { video_id: fake.id }; };
  p.getPlayerResponse = function () { return fake.response; };
  p.unMute = function () {}; p.setVolume = function () {}; p.setPlaybackQualityRange = function () {};
  setInterval(function () { if (fake.state === 1 && !paused) fake.t += 0.25; }, 250);
  window.fakeEnd = function () { fake.state = 0; ended = true; paused = true; v.dispatchEvent(new Event('ended')); };
})();
"""

/// player.js dentro del WebKit de iOS: cola, siguiente automática, pausas, pantalla bloqueada y errores.
final class PlayerScriptTests: XCTestCase {
    private var web: WKWebView!
    private var recorder: Recorder!
    private let ids = ["aaaaaaaaaaa", "bbbbbbbbbbb", "ccccccccccc", "ddddddddddd"]

    override func setUpWithError() throws {
        try super.setUpWithError()
        MainThreadWatchdog.start()
        let source = try XCTUnwrap(YouTubePlayer.resource("player", "js"), "player.js no está en la app")
        let content = WKUserContentController()
        content.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        recorder = Recorder()
        content.add(recorder, name: "prisma")
        let config = WKWebViewConfiguration()
        config.userContentController = content
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 180), configuration: config)
        web.loadHTMLString("<html><body><script>\(fakePlayer)</script></body></html>",
                           baseURL: URL(string: "https://www.youtube-nocookie.com/embed/test"))
        XCTAssertTrue(spin(10) { self.recorder.count("ready") > 0 }, "player.js no avisó de que el reproductor está listo")
        let queue = ids.map { "{id:'\($0)', title:'Canción \($0.prefix(1))', artist:'Prueba'}" }.joined(separator: ",")
        js("__prisma.setQueue([\(queue)], -1)")
    }

    override func tearDown() {
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "prisma")
        web = nil
        super.tearDown()
    }

    @discardableResult
    private func js(_ script: String) -> Any? {
        var done = false
        var result: Any?
        web.evaluateJavaScript(script) { value, error in
            if let error { print("[T] JS: \(error)") }
            result = value
            done = true
        }
        spin(5) { done }
        return result
    }

    private func paused() -> Bool { js("document.querySelector('video').paused") as? Bool ?? false }

    func testPlaysAQueueAndAdvancesOnItsOwn() {
        js("__prisma.playIndex(0, 0)")
        XCTAssertTrue(spin(5) { self.recorder.count("started", id: self.ids[0]) > 0 }, "La primera canción no empezó")
        js("fakeEnd()")
        XCTAssertTrue(spin(5) { self.recorder.count("started", id: self.ids[1]) > 0 }, "No pasó sola a la siguiente")
        XCTAssertEqual(recorder.count("ended", id: ids[0]), 1)
        XCTAssertEqual(js("fake.loads.join(',')") as? String, "\(ids[0]),\(ids[1])")
    }

    func testPauseIsRespectedAndPlayResumes() {
        js("__prisma.playIndex(0, 0)")
        XCTAssertTrue(spin(5) { self.recorder.count("started") > 0 })
        js("__prisma.pause()")
        spin(1.5) { false }
        XCTAssertTrue(paused(), "La pausa no se respetó")
        js("__prisma.play()")
        XCTAssertTrue(spin(2) { !self.paused() }, "Play no volvió a sonar")
    }

    func testPauseFromIOSWhenLeavingTheAppIsUndone() {
        js("__prisma.playIndex(0, 0)")
        XCTAssertTrue(spin(5) { self.recorder.count("started") > 0 })
        spin(4.2) { false }   // fuera del arranque de la canción
        js("__prisma.background(true)")
        js("document.querySelector('video').pause()")   // lo que hace iOS al bloquear
        XCTAssertTrue(spin(2) { !self.paused() }, "No volvió a sonar tras la pausa de iOS")
        XCTAssertGreaterThan(recorder.count("autoResume"), 0)
    }

    /// La pausa de iOS llega ANTES que el aviso de la app (lo normal al bloquear): debe volver a sonar.
    func testPauseFromIOSBeforeTheAppNoticesIsUndone() {
        js("__prisma.playIndex(0, 0)")
        XCTAssertTrue(spin(5) { self.recorder.count("started") > 0 })
        setRealVisibility("visible")   // la app a la vista (aquí la página de prueba no está en pantalla)
        spin(4.2) { false }
        setRealVisibility("hidden")    // iOS la manda al fondo…
        js("document.querySelector('video').pause()")   // …y pausa antes de que la app se entere
        XCTAssertTrue(spin(1.5) { !self.paused() }, "No volvió a sonar cuando iOS pausó antes del aviso")
        XCTAssertEqual(recorder.count("userPause"), 0, "La pausa de iOS se tomó como pausa tuya")
    }

    /// Móvil bloqueado desde hace rato (página oculta): pausar en la pantalla bloqueada se respeta.
    func testPauseWhileLockedForAWhileIsRespected() {
        js("__prisma.playIndex(0, 0)")
        XCTAssertTrue(spin(5) { self.recorder.count("started") > 0 })
        setRealVisibility("visible")
        spin(1) { false }
        setRealVisibility("hidden")
        spin(6.5) { false }
        js("document.querySelector('video').pause()")
        spin(1.5) { false }
        XCTAssertTrue(paused(), "Volvió a sonar después de pausar con el móvil bloqueado")
        XCTAssertGreaterThan(recorder.count("userPause"), 0)
    }

    private func setRealVisibility(_ state: String) {
        js("Object.defineProperty(Document.prototype, 'visibilityState', {configurable: true, get: function () { return '\(state)'; }})")
    }

    func testStopAfterCurrentSong() {
        js("__prisma.playIndex(0, 0)")
        XCTAssertTrue(spin(5) { self.recorder.count("started", id: self.ids[0]) > 0 })
        js("__prisma.setStopAfter(true)")
        js("fakeEnd()")
        spin(1.5) { false }
        XCTAssertEqual(recorder.count("sleepStop"), 1, "El temporizador no paró al acabar la canción")
        XCTAssertEqual(js("fake.loads.join(',')") as? String, ids[0], "Pasó a la siguiente con el temporizador")
        js("__prisma.setQuality('alta'); __prisma.setAudioOnly(false); __prisma.setAudioOnly(true)")
        XCTAssertEqual(recorder.count("error"), 0)
    }

    func testPauseFromTheLockScreenIsRespected() {
        js("__prisma.playIndex(0, 0)")
        XCTAssertTrue(spin(5) { self.recorder.count("started") > 0 })
        spin(4.2) { false }
        js("__prisma.background(true)")
        spin(6.3) { false }   // ya pasó el momento de bloquear
        js("document.querySelector('video').pause()")   // pausa del usuario en la pantalla bloqueada
        spin(1.5) { false }
        XCTAssertTrue(paused(), "Volvió a sonar después de pausar en la pantalla bloqueada")
        XCTAssertGreaterThan(recorder.count("userPause"), 0)
    }

    func testLockScreenButtons() {
        js("__prisma.playIndex(0, 0)")
        XCTAssertTrue(spin(5) { self.recorder.count("started", id: self.ids[0]) > 0 })
        js("__prisma.remote('nexttrack')")
        XCTAssertTrue(spin(5) { self.recorder.count("started", id: self.ids[1]) > 0 }, "Siguiente no funcionó")
        js("__prisma.remote('seekto', {seekTime: 42})")
        XCTAssertEqual(js("fake.seeks[fake.seeks.length - 1]") as? Double, 42)
        js("__prisma.remote('pause')")
        spin(1) { false }
        XCTAssertTrue(paused())
        js("__prisma.remote('play')")
        XCTAssertTrue(spin(2) { !self.paused() })
        js("fake.t = 1")   // al principio de la canción, «anterior» va a la canción anterior
        js("__prisma.remote('previoustrack')")
        XCTAssertTrue(spin(5) { self.recorder.count("started", id: self.ids[0]) > 1 }, "Anterior no funcionó")
    }

    func testRepeatOne() {
        js("__prisma.setRepeat('one'); __prisma.playIndex(2, 0)")
        XCTAssertTrue(spin(5) { self.recorder.count("started", id: self.ids[2]) > 0 })
        js("fakeEnd()")
        spin(1) { false }
        XCTAssertEqual(js("fake.loads.join(',')") as? String, ids[2], "Con «repetir una» no debe cambiar de canción")
        XCTAssertEqual(js("fake.seeks[fake.seeks.length - 1]") as? Double, 0)
    }

    func testUnavailableSongIsReported() {
        js("fake.response = {playabilityStatus: {status: 'ERROR', reason: 'El vídeo no está disponible'}}")
        js("__prisma.playIndex(3, 0)")
        XCTAssertTrue(spin(5) { self.recorder.count("error", id: self.ids[3]) > 0 }, "No avisó de la canción no disponible")
    }
}

/// Archivos del reproductor y reglas de bloqueo.
final class YouTubeSetupTests: XCTestCase {
    func testPlayerFilesAreInTheApp() {
        let html = YouTubePlayer.resource("player", "html") ?? ""
        let js = YouTubePlayer.resource("player", "js") ?? ""
        XCTAssertTrue(html.contains("youtube-nocookie.com/embed/"), "player.html no está en la app")
        XCTAssertTrue(js.contains("window.__prisma"), "player.js no está en la app")
    }

    func testAdBlockRulesCompile() {
        let rules = (try? JSONSerialization.jsonObject(with: Data(AdBlock.rulesJSON.utf8))) as? [[String: Any]]
        XCTAssertGreaterThan(rules?.count ?? 0, 10)
        let id = "prisma-test-\(UUID().uuidString)"
        var compiled: Bool?
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: id, encodedContentRuleList: AdBlock.rulesJSON) { list, error in
            if let error { print("[T] Reglas: \(error)") }
            compiled = list != nil
            WKContentRuleListStore.default().removeContentRuleList(forIdentifier: id) { _ in }
        }
        XCTAssertTrue(spin(20) { compiled != nil })
        XCTAssertEqual(compiled, true)
    }

    func testPlayerWebViewSettings() {
        let config = YouTubePlayer.shared.webView.configuration
        XCTAssertTrue(config.allowsInlineMediaPlayback)
        XCTAssertEqual(config.mediaTypesRequiringUserActionForPlayback, [])
        XCTAssertTrue(config.userContentController.userScripts.contains { !$0.isForMainFrameOnly && $0.source.contains("__prisma") },
                      "player.js tiene que ir también dentro del reproductor integrado")
    }
}

/// Lectura de las respuestas de YouTube Music (sin internet).
final class YouTubeParsingTests: XCTestCase {
    private func json(_ text: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(text.utf8))
    }

    func testParsesSongResults() throws {
        let data = try json("""
        {"contents":[{"musicResponsiveListItemRenderer":{
          "playlistItemData":{"videoId":"fJ9rUzIMcZQ"},
          "flexColumns":[
            {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Bohemian Rhapsody"}]}}},
            {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Queen"},{"text":" • "},{"text":"A Night At The Opera"},{"text":" • "},{"text":"5:55"}]}}}
          ],
          "thumbnail":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"https://lh3.googleusercontent.com/x=w60-h60-l90-rj"},{"url":"https://lh3.googleusercontent.com/x=w120-h120-l90-rj"}]}}}
        }},{"musicResponsiveListItemRenderer":{
          "flexColumns":[
            {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Despacito","navigationEndpoint":{"watchEndpoint":{"videoId":"kJQP7kiw5Fk"}}}]}}},
            {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Canción"},{"text":" • "},{"text":"Luis Fonsi"},{"text":" • "},{"text":"4:41"}]}}}
          ]
        }}]}
        """)
        let songs = YouTubeSearch.parseSearch(data)
        XCTAssertEqual(songs.map(\.id), ["fJ9rUzIMcZQ", "kJQP7kiw5Fk"])
        XCTAssertEqual(songs.first?.title, "Bohemian Rhapsody")
        XCTAssertEqual(songs.first?.artist, "Queen")
        XCTAssertEqual(songs.first?.album, "A Night At The Opera")
        XCTAssertEqual(songs.first?.duration, 355)
        XCTAssertEqual(songs.first?.thumbnail, "https://lh3.googleusercontent.com/x=w544-h544-l90-rj")
        XCTAssertEqual(songs.last?.artist, "Luis Fonsi")
        XCTAssertEqual(songs.last?.duration, 281)
    }

    func testParsesRadio() throws {
        let data = try json("""
        {"contents":[{"playlistPanelVideoRenderer":{"videoId":"r3mRYUPUkP8","title":{"runs":[{"text":"Dígale"}]},
          "longBylineText":{"runs":[{"text":"David Bisbal"},{"text":" • "},{"text":"Corazón Latino"},{"text":" • "},{"text":"2002"}]},
          "lengthText":{"runs":[{"text":"4:23"}]}}}]}
        """)
        let songs = YouTubeSearch.parseRadio(data)
        XCTAssertEqual(songs.count, 1)
        XCTAssertEqual(songs.first?.title, "Dígale")
        XCTAssertEqual(songs.first?.artist, "David Bisbal")
        XCTAssertEqual(songs.first?.album, "Corazón Latino")
        XCTAssertEqual(songs.first?.duration, 263)
    }

    func testDurationsAndIDs() {
        XCTAssertEqual(YouTubeSearch.parseDuration("3:45"), 225)
        XCTAssertEqual(YouTubeSearch.parseDuration("1:02:03"), 3723)
        XCTAssertNil(YouTubeSearch.parseDuration("2751 M reproducciones"))
        XCTAssertTrue(YouTubeSearch.isValidID("kJQP7kiw5Fk"))
        XCTAssertFalse(YouTubeSearch.isValidID("a'b"))
        XCTAssertFalse(YouTubeSearch.isValidID(""))
    }

    func testRecentAndFavoritesAreSaved() throws {
        let suite = "prisma.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = YouTubeSong(id: "aaaaaaaaaaa", title: "A", artist: "X", album: "", duration: 100, thumbnail: "")
        let b = YouTubeSong(id: "bbbbbbbbbbb", title: "B", artist: "Y", album: "", duration: 0, thumbnail: "")
        let library = YouTubeLibrary(defaults: defaults)
        library.remember(a)
        library.remember(b)
        library.remember(a)
        XCTAssertEqual(library.recent.map(\.id), [a.id, b.id])
        library.toggleFavorite(b)
        XCTAssertTrue(library.isFavorite(b))
        let reopened = YouTubeLibrary(defaults: defaults)
        XCTAssertEqual(reopened.recent.map(\.id), [a.id, b.id])
        XCTAssertEqual(reopened.favorites.map(\.id), [b.id])
        library.toggleFavorite(b)
        XCTAssertFalse(library.isFavorite(b))
    }
}

/// Con internet: búsqueda real y canciones reales sonando en el reproductor de la app.
/// (Si YouTube le pide verificación al servidor de pruebas, se indica y se omite.)
final class YouTubeLiveTests: XCTestCase {
    func testSearchFindsSongs() async throws {
        let found: [YouTubeSong]
        do {
            found = try await YouTubeSearch.search("queen bohemian rhapsody")
        } catch {
            throw XCTSkip("Sin respuesta de YouTube Music: \(error.localizedDescription)")
        }
        print("[T] Búsqueda: \(found.count) canciones; primera: \(found.first?.title ?? "-") · \(found.first?.artist ?? "-")")
        XCTAssertGreaterThan(found.count, 3)
        XCTAssertTrue(found.allSatisfy { YouTubeSearch.isValidID($0.id) && !$0.title.isEmpty })
    }

    func testPlaysRealSongsWithoutAds() throws {
        MainThreadWatchdog.start()
        let player = YouTubePlayer.shared
        let loaded = spin(40) { player.isReady }
        print("[T] Reproductor integrado listo: \(loaded)")
        let songs = [
            YouTubeSong(id: "fJ9rUzIMcZQ", title: "Bohemian Rhapsody", artist: "Queen", album: "", duration: 355,
                        thumbnail: "https://i.ytimg.com/vi/fJ9rUzIMcZQ/mqdefault.jpg"),
            YouTubeSong(id: "kJQP7kiw5Fk", title: "Despacito", artist: "Luis Fonsi", album: "", duration: 281,
                        thumbnail: "https://i.ytimg.com/vi/kJQP7kiw5Fk/mqdefault.jpg")
        ]
        var start = Date()
        player.play(songs, startAt: 0, radio: false)
        let first = spin(45) { player.isPlaying && player.current?.id == songs[0].id && player.elapsed > 1 }
        print(String(format: "[T] YouTube 1ª canción: suena=%@ t=%.1f en %.1f s", "\(first)", player.elapsed, Date().timeIntervalSince(start)))
        guard first else {
            let log = Log.shared.text
            if log.contains("LOGIN_REQUIRED") || log.localizedCaseInsensitiveContains("bot") {
                throw XCTSkip("YouTube pide verificación a este servidor (pasa en la nube, no en un móvil)")
            }
            XCTFail("La canción de YouTube no sonó. Registro:\n\(log)")
            return
        }
        start = Date()
        player.next()
        let second = spin(45) { player.isPlaying && player.current?.id == songs[1].id && player.elapsed > 1 }
        print(String(format: "[T] YouTube siguiente: suena=%@ en %.1f s", "\(second)", Date().timeIntervalSince(start)))
        XCTAssertTrue(second, "La siguiente canción no sonó")
        XCTAssertFalse(Log.shared.text.contains("Anuncio"), "Apareció un anuncio")
        player.pause()
        XCTAssertTrue(spin(5) { !player.isPlaying }, "La pausa no funcionó")
    }

    /// Control: ¿este simulador reproduce sonido en WebKit? (un tono generado en la página, sin internet).
    /// Si no, que YouTube no suene aquí no dice nada del iPhone.
    func testWebViewCanPlaySoundHere() throws {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 120, height: 80), configuration: config)
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first
        window?.addSubview(web)
        defer { web.removeFromSuperview() }
        web.loadHTMLString("<html><body><script>\(Self.toneScript)</script></body></html>",
                           baseURL: URL(string: "https://localhost/"))
        var info = "sin respuesta"
        var position = 0.0
        let played = spin(15) {
            web.evaluateJavaScript(Self.toneProbe) { result, _ in
                info = result as? String ?? "?"
                position = Double(info.split(separator: "|").first ?? "") ?? 0
            }
            return position > 0.5
        }
        print("[T] Control: tono en WebKit suena=\(played) (t|listo|pausado|error = \(info))")
        XCTAssertTrue(played, "Este simulador no reproduce sonido en WebKit: la prueba con YouTube real no es concluyente aquí")
    }

    private static let toneProbe = "window.__tone ? [__tone.currentTime.toFixed(2), __tone.readyState, __tone.paused, window.__toneErr || ''].join('|') : 'nada'"

    /// Genera 3 s de tono (WAV) y lo reproduce.
    private static let toneScript = """
    (function () {
      var rate = 8000, n = rate * 3, buf = new ArrayBuffer(44 + n * 2), d = new DataView(buf);
      function s(o, t) { for (var i = 0; i < t.length; i++) d.setUint8(o + i, t.charCodeAt(i)); }
      s(0, 'RIFF'); d.setUint32(4, 36 + n * 2, true); s(8, 'WAVE'); s(12, 'fmt ');
      d.setUint32(16, 16, true); d.setUint16(20, 1, true); d.setUint16(22, 1, true);
      d.setUint32(24, rate, true); d.setUint32(28, rate * 2, true); d.setUint16(32, 2, true); d.setUint16(34, 16, true);
      s(36, 'data'); d.setUint32(40, n * 2, true);
      for (var i = 0; i < n; i++) d.setInt16(44 + i * 2, Math.sin(i / rate * 2 * Math.PI * 440) * 4000, true);
      window.__tone = new Audio(URL.createObjectURL(new Blob([buf], { type: 'audio/wav' })));
      window.__tone.play().catch(function (e) { window.__toneErr = String(e); });
    })();
    """
}
