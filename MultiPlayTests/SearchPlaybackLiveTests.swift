import WebKit
import XCTest
@testable import MultiPlay

/// Buscar → «Éxitos del momento» → tocar una canción, con YouTube de verdad (necesita internet).
///
/// Hace lo mismo que la pantalla Buscar (buscar, dejar preparada la primera canción y tocar
/// otra) y registra cada segundo qué hacen la app y la página. Es un diagnóstico: se ejecuta
/// aparte y no bloquea la creación del IPA si YouTube no responde desde la máquina de pruebas.
final class SearchPlaybackLiveTests: XCTestCase {
    private var player: Player { .shared }
    private var youtube: YouTubeController { .shared }
    private let query = "éxitos del momento"

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
        youtube.stopBackend()
        AudioRouter.shared.activate(.player)
        player.pause()
        // Página neutra (como al abrir la app sin nada sonando): Buscar podrá precargar.
        youtube.webView.loadHTMLString("<html><body>inicio</body></html>",
                                       baseURL: URL(string: "https://m.youtube.com/"))
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    }

    override func tearDown() {
        player.pause()
        youtube.stopBackend()
        super.tearDown()
    }

    // MARK: - Casos

    /// El caso del usuario: la primera canción queda precargada y se toca la tercera.
    @MainActor
    func test1_tapThirdSongAfterPrewarm() async throws {
        let found = try await results()
        youtube.prewarm(videoID: found[0].ref, startAt: 0)
        try await Task.sleep(nanoseconds: 9_000_000_000)
        log("antes del toque | yt: \(youtube.debugSummary) | página: \(await probe())")
        player.play(found, startAt: 2, from: "Búsqueda: \(query)")
        await expectAudible("tercera", found[2])
    }

    /// Se toca justo la canción precargada.
    @MainActor
    func test2_tapPrewarmedSong() async throws {
        let found = try await results()
        youtube.prewarm(videoID: found[0].ref, startAt: 0)
        try await Task.sleep(nanoseconds: 9_000_000_000)
        player.play(found, startAt: 0, from: "Búsqueda: \(query)")
        await expectAudible("precargada", found[0])
    }

    /// Se toca una canción mientras la precarga aún se está descargando.
    @MainActor
    func test3_tapWhilePrewarmLoads() async throws {
        let found = try await results()
        youtube.prewarm(videoID: found[0].ref, startAt: 0)
        try await Task.sleep(nanoseconds: 800_000_000)
        player.play(found, startAt: 1, from: "Búsqueda: \(query)")
        await expectAudible("durante la precarga", found[1])
    }

    /// Control: sin precarga.
    @MainActor
    func test4_tapWithoutPrewarm() async throws {
        let found = try await results()
        player.play(found, startAt: 1, from: "Búsqueda: \(query)")
        await expectAudible("sin precarga", found[1])
    }

    /// Siguiente canción de la lista de búsqueda (cambio dentro de la misma página).
    @MainActor
    func test5_nextSongAfterSearch() async throws {
        let found = try await results()
        player.play(found, startAt: 0, from: "Búsqueda: \(query)")
        let first = await watch("primera", found[0], seconds: 30)
        guard first.playing else {
            XCTFail("La primera canción no sonó; no se puede probar Siguiente")
            return
        }
        player.next()
        await expectAudible("siguiente", found[1])
    }

    /// Motor rápido con YouTube de verdad: cuánto tarda cada canción en sonar.
    @MainActor
    func test7_fastEngine() async throws {
        YouTubeEngine.forceEnabled = true
        defer {
            player.pause()
            YouTubeEngine.shared.stop()
            YouTubeEngine.forceEnabled = nil
        }
        YouTubeEngine.shared.forgetWebOnly()
        DiagLog.shared.clear()
        YouTubeEngine.shared.start()
        let found = try await results()
        try await Task.sleep(nanoseconds: 6_000_000_000)   // como al abrir la app: el reproductor ya está listo
        log("motor listo: \(YouTubeEngine.shared.isReady)")
        var sounded = 0
        for i in 0..<min(4, found.count) {
            let item = found[i]
            let t0 = Date()
            player.play(found, startAt: i, from: "Motor")
            var ok = false
            for _ in 0..<64 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if !YouTubeBackend.engineActive { break }
                if player.isPlaying, player.current?.id == item.id, player.elapsed > 0.3 { ok = true; break }
            }
            if ok { sounded += 1 }
            log(String(format: "motor %d «%@»: %@ en %.1f s · motor: %@ · aviso: %@", i, item.title,
                       ok ? "SUENA" : "NO SONÓ", Date().timeIntervalSince(t0),
                       YouTubeBackend.engineActive ? "sí (\(YouTubeEngine.shared.variant.label))" : "no (pasó a la web)", player.notice ?? "-") + " · YouTube dice: \(YouTubeEngine.shared.lastPlayerMessage)")
        }
        let probe: String = await withCheckedContinuation { cont in
            YouTubeEngine.shared.webView.evaluateJavaScript(
                "(function(){var f=document.querySelector('iframe');var t='';try{t=f.contentDocument.body.innerText.replace(/\\s+/g,' ').slice(0,200);}catch(e){t='sin acceso: '+e;}return JSON.stringify({ready:ready,cur:cur,s:state(),frame:t});})()"
            ) { v, e in cont.resume(returning: (v as? String) ?? "error \(e?.localizedDescription ?? "-")") }
        }
        log("reproductor: \(probe)")
        log("registro:\n" + DiagLog.shared.lines.suffix(40).joined(separator: "\n"))
        log("RESULTADO MOTOR: \(sounded) de \(min(4, found.count)) sonaron")
        XCTAssertGreaterThan(sounded, 0, "El motor rápido no reprodujo nada")
    }

    /// El botón «Iniciar sesión»: ¿Google deja entrar desde la app o la bloquea por ser un navegador integrado?
    /// Solo mira la página (no escribe nada).
    @MainActor
    func test6_signInPageLoads() async throws {
        youtube.openSignIn()
        var last = ""
        for s in [3, 6, 10, 15] {
            try? await Task.sleep(nanoseconds: UInt64(s == 3 ? 3 : (s == 6 ? 3 : (s == 10 ? 4 : 5))) * 1_000_000_000)
            last = await signInProbe()
            log("inicio de sesión \(s)s | \(last)")
        }
        let shot = await snapshot()
        if let shot {
            let a = XCTAttachment(image: shot)
            a.name = "inicio-de-sesion"
            a.lifetime = .keepAlways
            add(a)
        }
        let lower = last.lowercased()
        let blocked = lower.contains("may not be secure") || lower.contains("no sea seguro") || lower.contains("no es seguro")
            || lower.contains("disallowed_useragent") || lower.contains("couldn’t sign you in") || lower.contains("no se ha podido iniciar")
        log(blocked ? "RESULTADO: GOOGLE BLOQUEA EL INICIO DE SESIÓN EN LA APP" : "RESULTADO: la página de inicio de sesión carga")
        XCTAssertFalse(blocked, "Google bloquea el inicio de sesión dentro de la app")
        XCTAssertTrue(last.contains("\"email\":true") || last.contains("Correo electrónico") || last.contains("Email or phone"), "No aparece el campo de correo")
    }

    @MainActor
    private func signInProbe() async -> String {
        let js = #"""
        (function(){
          var t = ((document.body && document.body.innerText) || '').replace(/\s+/g, ' ').slice(0, 300);
          return JSON.stringify({ host: location.host, path: location.pathname, title: document.title,
                                  email: !!document.querySelector('input[type=email]'), text: t });
        })()
        """#
        return await withCheckedContinuation { cont in
            youtube.webView.evaluateJavaScript(js) { value, error in
                cont.resume(returning: (value as? String) ?? "error: \(error?.localizedDescription ?? "-")")
            }
        }
    }

    @MainActor
    private func snapshot() async -> UIImage? {
        await withCheckedContinuation { cont in
            youtube.webView.takeSnapshot(with: nil) { image, _ in cont.resume(returning: image) }
        }
    }

    // MARK: - Ayudas

    private func log(_ s: String) { print("[LIVE] \(name): \(s)") }

    @MainActor
    private func results() async throws -> [MediaItem] {
        let found: [MediaItem]
        do {
            found = MediaItem.list(try await YouTubeSearch.search(query))
        } catch {
            throw XCTSkip("No se pudo buscar en YouTube desde la máquina de pruebas: \(error)")
        }
        log("«\(query)»: \(found.count) resultados")
        for (i, item) in found.prefix(5).enumerated() {
            log("  \(i): \(item.ref) «\(item.title)» — \(item.artist) (\(Int(item.duration)) s)")
        }
        if found.count < 3 { throw XCTSkip("Pocos resultados") }
        return found
    }

    @MainActor
    private func expectAudible(_ label: String, _ item: MediaItem) async {
        let r = await watch(label, item)
        XCTAssertTrue(r.playing, "\(label): la canción tocada no empezó a sonar")
        if r.playing { XCTAssertTrue(r.audible, "\(label): avanza pero está silenciada") }
    }

    /// Espera a que la canción suene de verdad (la app la da por sonando y el vídeo avanza).
    @MainActor
    private func watch(_ label: String, _ item: MediaItem, seconds: Int = 35) async -> (playing: Bool, audible: Bool) {
        var startTime: Double?
        for s in 1...seconds {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            let page = await probe()
            log("\(label) \(s)s | app: playing=\(player.isPlaying) buffering=\(player.isBuffering) " +
                "error=\(player.isError) aviso=\(player.notice ?? "-") actual=\(player.current?.ref ?? "-") " +
                "t=\(Int(player.elapsed)) | yt: \(youtube.debugSummary) | página: \(page)")
            guard let data = page.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            let vid = json["vid"] as? String ?? ""
            let t = json["t"] as? Double ?? 0
            let paused = json["paused"] as? Bool ?? true
            guard vid == item.ref, !paused else { continue }
            if startTime == nil { startTime = t }
            if let first = startTime, t > first + 1.5, player.isPlaying, player.current?.id == item.id {
                let muted = (json["muted"] as? Bool ?? false) || (json["ytMuted"] as? Bool ?? false)
                log("\(label): SUENA (silenciada: \(muted))")
                return (true, !muted)
            }
        }
        log("\(label): NO SONÓ")
        return (false, false)
    }

    @MainActor
    private func probe() async -> String {
        await withCheckedContinuation { cont in
            youtube.webView.evaluateJavaScript(Self.probeJS) { result, error in
                cont.resume(returning: (result as? String) ?? "error JS: \(error?.localizedDescription ?? "sin resultado")")
            }
        }
    }

    private static let probeJS = #"""
    (function () {
      function s(f) { try { return f(); } catch (e) { return null; } }
      var p = document.getElementById('movie_player'), v = document.querySelector('video');
      return JSON.stringify({
        path: location.pathname + location.search,
        title: document.title,
        api: !!(p && p.loadVideoById),
        vid: s(function () { return p.getVideoData().video_id; }),
        state: s(function () { return p.getPlayerState(); }),
        ytMuted: s(function () { return p.isMuted(); }),
        paused: v ? v.paused : null,
        muted: v ? v.muted : null,
        t: v ? Math.round(v.currentTime * 10) / 10 : null,
        ready: v ? v.readyState : null,
        hold: window.__mpHold, want: window.__mpWant, ms: window.__mpMSInfo,
        stored: s(function () { return localStorage.getItem('yt-player-volume'); }),
        err: s(function () {
          var e = document.querySelector('.ytp-error-content-wrap-reason, .ytp-error, ytm-player-error-message-renderer');
          return e ? e.textContent.replace(/\s+/g, ' ').trim().slice(0, 120) : '';
        }),
        text: ((document.body && document.body.innerText) || '').replace(/\s+/g, ' ').slice(0, 140)
      });
    })()
    """#
}
