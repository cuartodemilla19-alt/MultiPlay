import WebKit
import XCTest
@testable import MultiPlay

/// Recoge los mensajes que la página envía a la app.
private final class Recorder: NSObject, WKScriptMessageHandler {
    var events: [String] = []
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any], let event = body["ev"] as? String { events.append(event) }
    }
}

/// El código que va dentro de la página de YouTube, probado en una página local (sin internet).
final class PageScriptTests: XCTestCase {
    private var web: WKWebView!
    private var recorder: Recorder!

    override func setUp() {
        super.setUp()
        MainThreadWatchdog.start()
        let content = WKUserContentController()
        content.addUserScript(WKUserScript(source: PageScripts.atStart, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        recorder = Recorder()
        content.add(recorder, name: "prisma")
        let config = WKWebViewConfiguration()
        config.userContentController = content
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: config)
        web.loadHTMLString("<html><body><div id='app'></div></body></html>", baseURL: URL(string: "https://m.youtube.com/"))
        XCTAssertTrue(spin(10) { self.js("typeof window.__prisma") as? String == "object" }, "El script no se cargó en la página")
    }

    override func tearDown() {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "prisma")
        web = nil
        super.tearDown()
    }

    @discardableResult
    private func js(_ script: String) -> Any? {
        var done = false
        var result: Any?
        web.evaluateJavaScript(script) { value, _ in result = value; done = true }
        spin(5) { done }
        return result
    }

    func testRemovesAdsFromThePlayerResponse() {
        let parsed = js("""
            JSON.stringify(JSON.parse('{"adPlacements":[1],"playerAds":[2],"adSlots":[3],"videoDetails":{"title":"x"}}'))
            """) as? String
        XCTAssertEqual(parsed, #"{"videoDetails":{"title":"x"}}"#)

        let nested = js("""
            JSON.stringify(JSON.parse('[{"playerResponse":{"adPlacements":[1],"streamingData":{}}}]'))
            """) as? String
        XCTAssertEqual(nested, #"[{"playerResponse":{"streamingData":{}}}]"#)

        let initial = js("""
            window.ytInitialPlayerResponse = { adPlacements: [1], playerAds: [1], videoDetails: { videoId: 'a' } };
            JSON.stringify(window.ytInitialPlayerResponse)
            """) as? String
        XCTAssertEqual(initial, #"{"videoDetails":{"videoId":"a"}}"#)

        js("""
            new Response('{"adPlacements":[1],"playabilityStatus":{"status":"OK"}}').json()
              .then(function (o) { window.__fetched = JSON.stringify(o); });
            1
            """)
        XCTAssertTrue(spin(5) { self.js("window.__fetched || ''") as? String == #"{"playabilityStatus":{"status":"OK"}}"# },
                      "Las respuestas de red siguen trayendo anuncios")
    }

    func testPageAlwaysBelievesItIsVisible() {
        XCTAssertEqual(js("document.visibilityState") as? String, "visible")
        XCTAssertEqual(js("document.hidden") as? Bool, false)
    }

    func testSkipsAdsAndRemovesTheAdBlockerWarning() {
        js("""
            var p = document.createElement('div');
            p.className = 'html5-video-player ad-showing';
            var b = document.createElement('button');
            b.className = 'ytp-ad-skip-button';
            b.onclick = function () { window.__skipped = (window.__skipped || 0) + 1; p.className = 'html5-video-player'; };
            p.appendChild(b);
            document.body.appendChild(p);
            document.body.appendChild(document.createElement('ytm-enforcement-message-view-model'));
            1
            """)
        XCTAssertTrue(spin(3) { (self.js("window.__skipped || 0") as? Int ?? 0) >= 1 }, "No pulsó «Saltar anuncio»")
        XCTAssertTrue(recorder.events.contains("ad"))
        XCTAssertTrue(spin(3) { self.js("document.querySelector('ytm-enforcement-message-view-model') ? 1 : 0") as? Int == 0 },
                      "El aviso de bloqueador sigue en pantalla")
    }

    private func addAudio() {
        js("""
            var a = document.createElement('audio');
            a.id = 'snd';
            a.play = function () { window.__played = (window.__played || 0) + 1; return Promise.resolve(); };
            document.body.appendChild(a);
            1
            """)
    }

    private var played: Int { js("window.__played || 0") as? Int ?? 0 }

    func testPauseByTheUserIsRespected() {
        addAudio()
        js("document.getElementById('snd').dispatchEvent(new Event('pause')); 1")
        XCTAssertTrue(spin(2) { self.recorder.events.contains("userPause") })
        spin(0.8) { false }
        XCTAssertEqual(played, 0, "Se reanudó una pausa del usuario")
    }

    func testPauseCausedByLockingThePhoneResumes() {
        addAudio()
        js("window.__prismaBG = Date.now(); document.getElementById('snd').dispatchEvent(new Event('pause')); 1")
        XCTAssertTrue(spin(2) { self.played == 1 }, "No volvió a sonar tras bloquear la pantalla")
        XCTAssertFalse(recorder.events.contains("userPause"))
    }

    func testLockScreenPauseIsNotUndone() {
        addAudio()
        js("window.__prismaBG = Date.now(); window.__prisma.pause(); document.getElementById('snd').dispatchEvent(new Event('pause')); 1")
        spin(0.8) { false }
        XCTAssertEqual(played, 0, "Se reanudó aunque se pulsó pausa en la pantalla bloqueada")
    }

    func testCallOrOtherAppIsNotInterrupted() {
        addAudio()
        js("window.__prismaBG = Date.now(); window.__prismaHold = true; document.getElementById('snd').dispatchEvent(new Event('pause')); 1")
        spin(0.8) { false }
        XCTAssertEqual(played, 0, "Se reanudó durante una llamada")
    }

    func testOldBackgroundPausesAreNotResumed() {
        addAudio()
        js("window.__prismaBG = Date.now() - 60000; document.getElementById('snd').dispatchEvent(new Event('pause')); 1")
        spin(0.8) { false }
        XCTAssertEqual(played, 0)
    }
}

final class AdBlockTests: XCTestCase {
    func testRulesCompileInWebKit() throws {
        let data = Data(AdBlock.rulesJSON.utf8)
        let rules = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertGreaterThan(rules.count, 15)

        let id = "prisma-test-\(UUID().uuidString)"
        var compiled: WKContentRuleList?
        var failure: Error?
        var done = false
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: id, encodedContentRuleList: AdBlock.rulesJSON) {
            compiled = $0; failure = $1; done = true
        }
        XCTAssertTrue(spin(20) { done })
        XCTAssertNotNil(compiled, "WebKit rechazó las reglas: \(failure?.localizedDescription ?? "-")")
        WKContentRuleListStore.default().removeContentRuleList(forIdentifier: id) { _ in }
    }

    func testSearchAddress() {
        XCTAssertEqual(YouTubeBrowser.searchURL("bad bunny & co")?.absoluteString,
                       "https://m.youtube.com/results?search_query=bad%20bunny%20%26%20co")
        XCTAssertEqual(YouTubeBrowser.searchURL("canción #1")?.absoluteString,
                       "https://m.youtube.com/results?search_query=canci%C3%B3n%20%231")
    }

    func testBrowserIsSetUpToPlayInsideTheApp() {
        let config = YouTubeBrowser.shared.webView.configuration
        XCTAssertTrue(config.allowsInlineMediaPlayback)
        XCTAssertTrue(config.mediaTypesRequiringUserActionForPlayback.isEmpty)
        XCTAssertTrue(config.applicationNameForUserAgent?.contains("Safari") == true)
    }
}
