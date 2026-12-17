import AVFoundation
import UIKit
import WebKit

/// Motor rápido de YouTube (desde la 2.9).
///
/// Antes cada canción abría la web móvil completa de YouTube (recomendaciones, comentarios,
/// imágenes…) y eso tardaba. Ahora la app tiene siempre listo un reproductor ligero: una página
/// mínima con solo el reproductor oficial de YouTube para apps (IFrame Player API, el mismo que
/// usa la librería de Google para iOS). Poner una canción es solo "carga este vídeo" en un
/// reproductor que ya está abierto.
///
/// - La pantalla bloqueada y CarPlay se atienden dentro del reproductor (aunque la app duerma).
/// - Al acabar una canción, el reproductor pone la siguiente de la cola él mismo (sin huecos).
/// - Si un vídeo no permite este reproductor o YouTube pide iniciar sesión, la canción pasa a la
///   web de siempre (`YouTubeController`) sin que se pierda.
final class YouTubeEngine: NSObject, ObservableObject {
    static let shared = YouTubeEngine()

    /// Opción de Ajustes "Motor rápido de YouTube".
    static let defaultsKey = "youtubeFastEngine"
    /// Las pruebas antiguas usan la web de siempre; las del motor lo activan con esto.
    static var forceEnabled: Bool?
    static var isEnabled: Bool {
        if let forced = forceEnabled { return forced }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return false }
        return UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    }

    let webView: WKWebView
    /// Canción que tiene ahora el motor (nil = el motor no está sonando nada de la app).
    private(set) var item: MediaItem?
    private(set) var isAudible = false
    private(set) var isReady = false

    private var pageLoaded = false
    private var pendingScripts: [String] = []
    private var requestedAt = Date()
    private var awaitingStart = false
    private var generation = 0
    /// Canción que la propia página ya puso (pantalla bloqueada o fin de canción): la app solo la adopta.
    private var adoptRef: String?
    private var lastTime: Double = 0
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var wasPlayingBeforeBackground = false
    private var lastQueueJSON = ""

    /// Vídeos que no admiten el reproductor integrado: van directos a la web.
    private var webOnly: Set<String> {
        didSet { UserDefaults.standard.set(Array(webOnly.suffix(400)), forKey: "youtubeWebOnly2") }
    }

    private override init() {
        webOnly = Set(UserDefaults.standard.stringArray(forKey: "youtubeWebOnly2") ?? [])
        let ucc = WKUserContentController()
        let config = WKWebViewConfiguration()
        config.userContentController = ucc
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true
        config.applicationNameForUserAgent = "Version/18.5 Mobile/15E148 Safari/604.1"
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 180), configuration: config)
        super.init()
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.navigationDelegate = self
        ucc.add(EngineMessageProxy(self), name: "eng")
        // Dentro del reproductor de YouTube: saltar anuncios (igual que en la web).
        ucc.addUserScript(WKUserScript(source: Self.frameScript, injectionTime: .atDocumentEnd, forMainFrameOnly: false))

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(willResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(didBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    // MARK: - Arranque

    /// Formas de presentarse ante YouTube. Si YouTube rechaza una (errores 152/153: "configuración del
    /// reproductor"), el motor prueba la siguiente él solo y recuerda la que funciona.
    enum Variant: Int, CaseIterable {
        case appIdentity, youtubeHost, noCookie
        var label: String {
            switch self {
            case .appIdentity: return "identidad de la app"
            case .youtubeHost: return "como youtube.com"
            case .noCookie: return "youtube-nocookie"
            }
        }
    }
    static let variantKey = "youtubeEngineVariant"
    private(set) var variant: Variant = Variant(rawValue: UserDefaults.standard.integer(forKey: YouTubeEngine.variantKey)) ?? .appIdentity {
        didSet { UserDefaults.standard.set(variant.rawValue, forKey: Self.variantKey) }
    }
    /// Variantes rechazadas en esta sesión; si fallan todas, el motor se aparta hasta reiniciar la app.
    private var rejectedVariants: Set<Variant> = []
    private(set) var unusable = false
    /// Ya sonó algo con la variante actual: un error 150 entonces es del vídeo, no del reproductor.
    private var proven = UserDefaults.standard.bool(forKey: "youtubeEngineProven") {
        didSet { UserDefaults.standard.set(proven, forKey: "youtubeEngineProven") }
    }
    /// Último mensaje que mostró el reproductor de YouTube (para el diagnóstico).
    private(set) var lastPlayerMessage = ""

    /// Deja el reproductor abierto y listo (se llama al abrir la app).
    func start() {
        guard Self.isEnabled, !unusable, !pageLoaded, !webView.isLoading else { return }
        DiagLog.shared.add("Motor rápido de YouTube: preparando el reproductor (\(variant.label))")
        webView.loadHTMLString(Self.html(for: variant), baseURL: URL(string: Self.baseURL(for: variant)))
    }

    /// Vuelve a abrir el reproductor desde cero (otra variante, o tras limpiar la caché).
    func reloadPage() {
        pageLoaded = false
        isReady = false
        pendingScripts = []
        lastQueueJSON = ""
        webView.stopLoading()
        guard Self.isEnabled, !unusable else { return }
        DiagLog.shared.add("Motor rápido: se reabre el reproductor (\(variant.label))")
        webView.loadHTMLString(Self.html(for: variant), baseURL: URL(string: Self.baseURL(for: variant)))
    }

    /// Tras "Limpiar caché de YouTube": todo vuelve a probarse desde el principio.
    func resetAfterCacheClear() {
        webOnly = []
        rejectedVariants = []
        proven = false
        unusable = false
        variant = .appIdentity
        lastPlayerMessage = ""
        let current = item
        stop()
        reloadPage()
        if let current, Player.shared.current?.id == current.id, Player.shared.wantsToPlay {
            load(current, autoplay: true, startAt: lastTime)
        }
    }

    // MARK: - Canciones

    /// Para las pruebas.
    func forgetWebOnly() { webOnly = []; rejectedVariants = []; unusable = false; variant = .appIdentity; proven = false }

    func canPlay(_ item: MediaItem) -> Bool {
        Self.isEnabled && !unusable && YouTubeSearch.isValidID(item.ref) && !webOnly.contains(item.ref)
    }

    func load(_ item: MediaItem, autoplay: Bool, startAt: Double) {
        start()
        // La página ya puso esta canción (Siguiente en la pantalla bloqueada, fin de canción): se adopta.
        if adoptRef == item.ref {
            adoptRef = nil
            self.item = item
            awaitingStart = false
            syncQueue()
            return
        }
        self.item = item
        generation += 1
        requestedAt = Date()
        awaitingStart = autoplay
        lastTime = startAt
        isAudible = false
        if autoplay { DiagLog.shared.add("Motor rápido: «\(item.title)»" + (isReady ? "" : " (reproductor aún preparándose)")) }
        run("mpLoad(\(Self.jsString(item.ref)),\(max(0, Int(startAt))),\(autoplay))")
        run("mpMeta(\(Self.json(Self.meta(item))))")
        syncQueue()
        if autoplay { watchdog(item, gen: generation) }
    }

    /// Deja la canción preparada (en pausa) para que el primer toque suene al instante.
    func prewarm(videoID id: String, startAt: Double) {
        start()
        guard item == nil, Self.isEnabled, YouTubeSearch.isValidID(id), !webOnly.contains(id) else { return }
        run("mpCue(\(Self.jsString(id)),\(max(0, Int(startAt))))")
    }

    func pause() {
        awaitingStart = false
        run("mpPause()")
    }

    func resume() {
        guard let item else { return }
        if !awaitingStart && !isAudible { requestedAt = Date() }
        run("mpPlay()")
        watchdog(item, gen: generation, resuming: true)
    }

    func seek(to t: Double) {
        guard t.isFinite else { return }
        lastTime = t
        run("mpSeek(\(max(0, t)))")
    }

    func stop() {
        guard item != nil else { return }
        item = nil
        adoptRef = nil
        awaitingStart = false
        isAudible = false
        generation += 1
        run("mpStop()")
    }

    func applyRate() {
        run("mpRate(\(AudioEffects.shared.speed))")
    }

    func setInterrupted(_ on: Bool) { run("mpInterrupted(\(on))") }

    func resumeIfStopped() {
        guard item != nil else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        run("mpResume()")
    }

    /// Siguiente y anterior para la pantalla bloqueada (y el fin de canción), por si la app duerme.
    func syncQueue() {
        guard let item, Player.shared.current?.ref == item.ref else { return }
        let n = Player.shared.pageNeighbors
        var q: [String: Any] = ["restart": n.restart, "autoNext": Player.shared.repeatMode != .one]
        if let next = n.next { q["next"] = ["id": next.ref, "meta": Self.meta(next)] }
        if let prev = n.prev { q["prev"] = ["id": prev.ref, "meta": Self.meta(prev)] }
        let json = Self.json(q)
        guard json != lastQueueJSON else { return }
        lastQueueJSON = json
        run("mpQueue(\(json))")
    }

    // MARK: - Lo que avisa el reproductor

    func receive(_ body: [String: Any]) {
        let ev = body["ev"] as? String ?? ""
        let id = body["id"] as? String ?? ""
        switch ev {
        case "ready":
            isReady = true
            DiagLog.shared.add("Motor rápido listo")
            lastQueueJSON = ""
            syncQueue()
            applyRate()
        case "remote":
            handleRemote(body)
        case "state", "tick":
            guard let item, id == item.ref else { return }
            let s = body["s"] as? Int ?? -1
            let t = body["t"] as? Double ?? 0
            let d = body["d"] as? Double ?? 0
            if t.isFinite { lastTime = t }
            Player.shared.backendTime(.youtube, id: item.id, elapsed: t, duration: d)
            switch s {
            case 1:
                if !proven { proven = true }
                if awaitingStart {
                    DiagLog.shared.add(String(format: "Suena «%@» (tardó %.1f s, motor rápido)", item.title,
                                              Date().timeIntervalSince(requestedAt)))
                }
                awaitingStart = false
                isAudible = true
                Player.shared.backendState(.youtube, id: item.id, playing: true, buffering: false)
            case 0:
                isAudible = false
                if ev == "state" { Player.shared.backendFinished(.youtube, id: item.id) }
            case 2:
                isAudible = false
                Player.shared.backendState(.youtube, id: item.id, playing: false, buffering: false)
            default:   // -1 sin empezar, 3 cargando, 5 preparada
                isAudible = false
                Player.shared.backendState(.youtube, id: item.id, playing: false, buffering: awaitingStart)
            }
        case "error":
            guard let item, id == item.ref else { return }
            let code = body["code"] as? Int ?? 0
            DiagLog.shared.add("Motor rápido: YouTube devolvió el error \(code) con «\(item.title)»")
            switch code {
            case 2, 100:
                awaitingStart = false
                isAudible = false
                Player.shared.backendFailed(.youtube, id: item.id,
                                            message: "Ese vídeo no está disponible. Prueba con otra versión de la canción.")
            case 101, 150 where proven:   // el motor ya funciona: es este vídeo el que no se deja
                fallBack(item, reason: "el vídeo no admite el reproductor integrado")
            default:   // 150 sin nada que haya sonado aún, 152, 153, 5…: YouTube rechaza cómo se presenta el reproductor
                tryNextVariant(item, code: code)
            }
        case "frameError":
            let text = (body["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, text != lastPlayerMessage {
                lastPlayerMessage = text
                DiagLog.shared.add("Motor rápido: el reproductor muestra «\(text.prefix(160))»")
            }
        default:
            break
        }
    }

    private func handleRemote(_ body: [String: Any]) {
        let action = body["action"] as? String ?? ""
        let handled = body["handled"] as? String
        DiagLog.shared.add("Motor rápido: \(action)" + (handled.map { " → \($0)" } ?? ""))
        switch (action, handled) {
        case ("play", _):
            Player.shared.resume()
        case ("pause", _):
            Player.shared.pause()
        case ("seekto", _), (_, "restart"?):
            let t = handled == "restart" ? 0 : (body["time"] as? Double ?? 0)
            Player.shared.notePageSeek(to: t)
        case (_, let ref?) where YouTubeSearch.isValidID(ref):
            // El reproductor ya cambió de canción: la cola de la app se pone al día y adopta la nueva.
            adoptRef = ref
            Player.shared.followPageTrack(ref: ref, forward: action == "nexttrack")
            if adoptRef == ref { adoptRef = nil }
        case ("nexttrack", _):
            Player.shared.next()
        case ("previoustrack", _):
            Player.shared.previous()
        case ("ended", _):
            if let item { Player.shared.backendFinished(.youtube, id: item.id) }
        default:
            break
        }
    }

    // MARK: - Si no arranca: a la web de siempre

    private func watchdog(_ item: MediaItem, gen: Int, resuming: Bool = false) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, self.generation == gen, self.item?.id == item.id, self.awaitingStart else { return }
            DiagLog.shared.add("Motor rápido: a los 2,5 s aún no suena, se insiste")
            self.run("mpPlay()")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (isReady ? 6 : 12)) { [weak self] in
            guard let self, self.generation == gen, self.item?.id == item.id, self.awaitingStart else { return }
            if !self.isReady {
                // El reproductor ni siquiera abrió: no es culpa del vídeo, se prueba otra forma.
                self.tryNextVariant(item, code: -1)
            } else {
                self.fallBack(item, reason: "no empezó a sonar")
            }
        }
    }

    private func tryNextVariant(_ item: MediaItem, code: Int) {
        rejectedVariants.insert(variant)
        guard let next = Variant.allCases.first(where: { !rejectedVariants.contains($0) }) else {
            DiagLog.shared.add("Motor rápido: YouTube rechazó todas las formas (error \(code)); se usa la web hasta reiniciar la app")
            unusable = true
            let at = lastTime
            stop()
            if Player.shared.current?.id == item.id { YouTubeController.shared.loadSong(item, autoplay: true, startAt: at) }
            return
        }
        DiagLog.shared.add("Motor rápido: YouTube rechazó «\(variant.label)» (error \(code)); se prueba «\(next.label)»")
        let at = lastTime
        variant = next
        proven = false
        stop()
        reloadPage()
        if Player.shared.current?.id == item.id { load(item, autoplay: true, startAt: at) }
    }

    private func fallBack(_ item: MediaItem, reason: String) {
        DiagLog.shared.add("Motor rápido: «\(item.title)» \(reason); se usa la web de YouTube")
        if YouTubeSearch.isValidID(item.ref) { webOnly.insert(item.ref) }
        let at = lastTime
        stop()
        guard Player.shared.current?.id == item.id else { return }
        YouTubeController.shared.loadSong(item, autoplay: true, startAt: at)
    }

    // MARK: - Segundo plano

    var isInBackground: Bool { UIApplication.shared.applicationState == .background }

    @objc private func willResignActive() {
        wasPlayingBeforeBackground = item != nil && isAudible
        run("mpBackground(true)")
    }

    @objc private func didBecomeActive() {
        run("mpBackground(false)")
        endBackgroundTask()
    }

    /// iOS pausa los vídeos web al salir de la app: el reproductor se reanuda él mismo y, por si acaso,
    /// la app insiste unos segundos.
    @objc private func didEnterBackground() {
        guard wasPlayingBeforeBackground else { return }
        endBackgroundTask()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "PrismaEngineResume") { [weak self] in
            self?.endBackgroundTask()
        }
        for delay in [0.1, 0.4, 0.9, 1.8, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.wasPlayingBeforeBackground, self.item != nil else { return }
                self.resumeIfStopped()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.endBackgroundTask() }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    // MARK: - Utilidades

    private func run(_ js: String) {
        guard pageLoaded else {
            pendingScripts.append(js)
            return
        }
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    private static func meta(_ item: MediaItem) -> [String: Any] {
        ["title": item.title, "artist": item.artist, "album": item.album, "artwork": item.artwork]
    }

    private static func json(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value),
              let s = String(data: data, encoding: .utf8) else { return "null" }
        return s
    }

    private static func jsString(_ s: String) -> String { json([s]).dropFirst().dropLast().description }
}

extension YouTubeEngine: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded = true
        let scripts = pendingScripts
        pendingScripts = []
        scripts.forEach { webView.evaluateJavaScript($0, completionHandler: nil) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        DiagLog.shared.add("Motor rápido: no cargó (\(error.localizedDescription))")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        DiagLog.shared.add("Motor rápido: no cargó (\(error.localizedDescription))")
    }

    /// Enlaces dentro del reproductor (logo de YouTube, "ver en YouTube"): no salen del motor.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.targetFrame?.isMainFrame == true, navigationAction.navigationType == .linkActivated {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        DiagLog.shared.add("Motor rápido: el reproductor se cerró; se vuelve a abrir")
        pageLoaded = false
        isReady = false
        lastQueueJSON = ""
        let current = item
        let at = lastTime
        item = nil
        start()
        if let current, Player.shared.current?.id == current.id { load(current, autoplay: true, startAt: at) }
    }
}

/// Evita el ciclo de retención WKUserContentController -> handler.
private final class EngineMessageProxy: NSObject, WKScriptMessageHandler {
    weak var engine: YouTubeEngine?
    init(_ engine: YouTubeEngine) { self.engine = engine }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        DispatchQueue.main.async { self.engine?.receive(body) }
    }
}

// MARK: - La página del reproductor

extension YouTubeEngine {
    /// Identidad de la app ante YouTube: desde 2025 el reproductor integrado exige saber qué app lo usa
    /// (cabecera Referer con el identificador de la app) y rechaza el resto con el error 152/153.
    static var appOrigin: String {
        let id = (Bundle.main.bundleIdentifier ?? "com.example.multiplay").lowercased()
        let host = id.filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
        return "https://\(host.isEmpty ? "com.example.multiplay" : host)"
    }

    /// Página mínima: solo el reproductor oficial (IFrame Player API).
    static func html(for v: Variant) -> String {
        let origin = v == .youtubeHost ? "https://www.youtube.com" : appOrigin
        let host = v == .noCookie ? "https://www.youtube-nocookie.com" : "https://www.youtube.com"
        return htmlTemplate.replacingOccurrences(of: "__ORIGIN__", with: origin).replacingOccurrences(of: "__HOST__", with: host)
    }

    static func baseURL(for v: Variant) -> String { v == .youtubeHost ? "https://www.youtube.com/" : appOrigin + "/" }

    private static let htmlTemplate = #"""
    <!doctype html><html><head>
    <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
    <meta name="referrer" content="strict-origin-when-cross-origin">
    <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}#p,iframe{position:absolute;left:0;top:0;width:100%;height:100%;border:0}</style>
    </head><body><div id="p"></div>
    <script>
    var P = null, ready = false, pending = [], want = false, bg = false, interrupted = false;
    var cur = '', userPause = 0, q = null, meta = null, rate = 1;
    function post(m) { try { window.webkit.messageHandlers.eng.postMessage(m); } catch (e) {} }
    function frameWin() { var f = document.querySelector('iframe'); return f ? f.contentWindow : null; }
    function num(f) { try { var v = f(); return isFinite(v) ? v : 0; } catch (e) { return 0; } }
    function state() { return P && P.getPlayerState ? num(function () { return P.getPlayerState(); }) : -1; }
    function report(ev, s) {
      if (!P || !cur) return;
      post({ ev: ev, id: cur, s: (s === undefined ? state() : s),
             t: num(function () { return P.getCurrentTime(); }), d: num(function () { return P.getDuration(); }) });
    }
    // El reproductor de YouTube está en otro marco: la cola y los datos de la canción se le pasan por mensaje.
    function sendToFrame() { var w = frameWin(); if (w) { try { w.postMessage({ mpApp: 1, q: q, meta: meta }, '*'); } catch (e) {} } }

    window.onYouTubeIframeAPIReady = function () {
      P = new YT.Player('p', {
        width: '100%', height: '100%', host: '__HOST__',
        playerVars: { playsinline: 1, controls: 0, rel: 0, iv_load_policy: 3, fs: 0, disablekb: 1,
                      autoplay: 1, enablejsapi: 1, origin: '__ORIGIN__', widget_referrer: '__ORIGIN__' },
        events: {
          onReady: function () {
            ready = true; post({ ev: 'ready' }); sendToFrame();
            var list = pending; pending = []; list.forEach(function (fn) { try { fn(); } catch (e) {} });
          },
          onStateChange: function (e) { onState(e.data); },
          onError: function (e) { post({ ev: 'error', id: cur, code: e.data }); }
        }
      });
    };
    var tag = document.createElement('script');
    tag.src = 'https://www.youtube.com/iframe_api';
    document.head.appendChild(tag);

    // El marco avisa cuando él mismo cambió de canción (pantalla bloqueada).
    window.addEventListener('message', function (e) {
      var d = e.data;
      if (d && typeof d === 'object' && d.mpFrame === 'loaded' && d.id) { cur = d.id; want = true; q = { restart: true }; meta = d.meta || null; }
    });

    function whenReady(fn) { if (ready) fn(); else pending.push(fn); }

    function mpLoad(id, t, play) {
      cur = id; want = !!play;
      whenReady(function () {
        if (play) P.loadVideoById({ videoId: id, startSeconds: t }); else P.cueVideoById({ videoId: id, startSeconds: t });
        try { P.setPlaybackRate(rate); } catch (e) {}
      });
      return 'ok';
    }
    function mpCue(id, t) { if (want) return; cur = id; whenReady(function () { if (!want) P.cueVideoById({ videoId: id, startSeconds: t }); }); }
    function mpPlay() { want = true; whenReady(function () { try { if (P.isMuted()) P.unMute(); } catch (e) {} P.playVideo(); }); }
    function mpPause() { want = false; userPause = Date.now(); if (ready) P.pauseVideo(); }
    function mpStop() { want = false; cur = ''; q = null; meta = null; sendToFrame(); if (ready) P.pauseVideo(); }
    function mpSeek(t) { whenReady(function () { P.seekTo(t, true); report('tick'); }); }
    function mpRate(r) { rate = r; if (ready) { try { P.setPlaybackRate(r); } catch (e) {} } }
    function mpMeta(m) { meta = m; sendToFrame(); }
    function mpQueue(x) { q = x; sendToFrame(); }
    function mpBackground(on) { bg = !!on; }
    function mpInterrupted(on) { interrupted = !!on; }
    function mpResume() {
      if (!ready || !want || interrupted || Date.now() - userPause < 1500) return;
      var s = state(); if (s === 2 || s === -1 || s === 5) P.playVideo();
    }

    function onState(s) {
      if (s === 1) sendToFrame();
      if (s === 0 && q && q.next && q.next.id && q.autoNext !== false) {
        // Fin de canción: la siguiente la pone el reproductor ya mismo (sin hueco, aunque la app duerma).
        var it = q.next; q = { restart: false }; meta = it.meta || null;
        mpLoad(it.id, 0, true); sendToFrame();
        post({ ev: 'remote', action: 'nexttrack', handled: it.id, auto: true });
        return;
      }
      report('state', s);
      // iOS pausa el vídeo al salir de la app o bloquear: se reanuda si nadie lo pausó.
      if (s === 2 && want && !interrupted && Date.now() - userPause > 1500) {
        setTimeout(function () { if (want && !interrupted && state() === 2) P.playVideo(); }, 60);
      }
    }
    setInterval(function () { var s = state(); if (s === 1 || s === 3) report('tick', s); }, 500);
    setInterval(function () { if (cur && state() !== 1) report('tick'); }, 3000);
    </script></body></html>
    """#

    /// Dentro del reproductor de YouTube (marco /embed): botones de la pantalla bloqueada y CarPlay
    /// (atendidos aquí mismo, aunque la app duerma), título y carátula de la app, y salto de anuncios.
    static let frameScript = #"""
    (function () {
      if (window.top === window || location.pathname.indexOf('/embed') !== 0) return;
      var q = null, meta = null, userPause = 0;
      function post(m) { try { window.webkit.messageHandlers.eng.postMessage(m); } catch (e) {} }
      function player() { return document.getElementById('movie_player'); }
      function video() { return document.querySelector('video'); }
      function now() { var v = video(); return v ? v.currentTime || 0 : 0; }

      window.addEventListener('message', function (e) {
        var d = e.data;
        if (d && typeof d === 'object' && d.mpApp) { q = d.q || null; meta = d.meta || null; setMeta(); claim(); }
      });

      function setMeta() {
        try {
          if (!meta || !window.MediaMetadata) return;
          navigator.mediaSession.metadata = new MediaMetadata({
            title: meta.title || '', artist: meta.artist || '', album: meta.album || '',
            artwork: meta.artwork ? [{ src: meta.artwork, sizes: '512x512' }] : [] });
        } catch (e) {}
      }

      function loadHere(it) {
        var p = player();
        if (!p || !p.loadVideoById) return false;
        p.loadVideoById({ videoId: it.id, startSeconds: 0 });
        meta = it.meta || null; setMeta();
        try { window.parent.postMessage({ mpFrame: 'loaded', id: it.id, meta: meta }, '*'); } catch (e) {}
        return true;
      }
      function track(forward) {
        if (!forward && ((q && q.restart) || now() > 4)) {
          var p0 = player(); if (p0 && p0.seekTo) p0.seekTo(0, true); else if (video()) video().currentTime = 0;
          post({ ev: 'remote', action: 'previoustrack', handled: 'restart' }); return;
        }
        var it = q && (forward ? q.next : q.prev);
        if (it && it.id && loadHere(it)) {
          q = { restart: true };
          post({ ev: 'remote', action: forward ? 'nexttrack' : 'previoustrack', handled: it.id });
        } else {
          post({ ev: 'remote', action: forward ? 'nexttrack' : 'previoustrack' });
        }
      }
      var actions = {
        play: function () { var v = video(); if (v) { var r = v.play(); if (r && r.catch) r.catch(function () {}); } post({ ev: 'remote', action: 'play' }); },
        pause: function () { userPause = Date.now(); var v = video(); if (v) v.pause(); post({ ev: 'remote', action: 'pause' }); },
        nexttrack: function () { track(true); },
        previoustrack: function () { track(false); },
        seekto: function (d) {
          if (!d || typeof d.seekTime !== 'number') return;
          var p = player(); if (p && p.seekTo) p.seekTo(d.seekTime, true); else if (video()) video().currentTime = d.seekTime;
          post({ ev: 'remote', action: 'seekto', time: d.seekTime });
        }
      };
      var orig = null;
      function claim() {
        try {
          var ms = navigator.mediaSession;
          if (!ms || !ms.setActionHandler) return;
          if (!orig) {
            orig = ms.setActionHandler.bind(ms);
            ms.setActionHandler = function () {};   // el reproductor de YouTube ya no los cambia
          }
          Object.keys(actions).forEach(function (a) { try { orig(a, actions[a]); } catch (e) {} });
          ['seekforward', 'seekbackward'].forEach(function (a) { try { orig(a, null); } catch (e) {} });
        } catch (e) {}
      }
      claim();
      document.addEventListener('play', function () { claim(); setMeta(); }, true);

      // Mensajes de error del reproductor ("vídeo no disponible", "inicia sesión"…): a la app, para el diagnóstico.
      var lastErr = '';
      setInterval(function () {
        var e = document.querySelector('.ytp-error, .ytp-error-content-wrap');
        var t = e && e.offsetParent !== null ? (e.innerText || '').replace(/\s+/g, ' ').trim() : '';
        if (t && t !== lastErr) { lastErr = t; post({ ev: 'frameError', text: t }); }
      }, 700);

      // Anuncios: se saltan.
      setInterval(function () {
        var p = document.querySelector('#movie_player, .html5-video-player');
        if (!p || !(p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting'))) return;
        var b = document.querySelector('.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button');
        if (b) { b.click(); return; }
        var v = video();
        if (v && isFinite(v.duration) && v.duration > 0) v.currentTime = v.duration;
      }, 400);
    })();
    """#
}
