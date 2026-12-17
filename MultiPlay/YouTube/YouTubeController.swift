import AVFoundation
import UIKit
import WebKit

struct YouTubeFavorite: Codable, Identifiable, Hashable {
    var id: String { url }
    let title: String
    let url: String
}

/// Motor de YouTube: un único WKWebView (m.youtube.com) con bloqueo de anuncios.
///
/// - **Reproductor de la app**: el Player le pide canciones; el WebView, oculto, cambia de
///   vídeo con `loadVideoById` sin recargar la página. Al abrir la app se deja precargado
///   (en pausa y en silencio) para que la primera canción empiece al momento.
/// - **Navegador**: la pestaña YouTube muestra la web completa.
final class YouTubeController: NSObject, ObservableObject {
    static let shared = YouTubeController()

    enum Home: String, CaseIterable, Identifiable {
        case youtube = "https://m.youtube.com"
        case music = "https://music.youtube.com"
        var id: String { rawValue }
        var label: String { self == .youtube ? "YouTube" : "YouTube Music" }
    }

    let webView: WKWebView
    private let contentController: WKUserContentController
    private var ruleList: WKContentRuleList?
    private var isReady = false
    private var pendingWhenReady: [() -> Void] = []

    // MARK: Vídeo abierto en el navegador
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var artwork: UIImage?
    @Published private(set) var isPlaying = false
    @Published private(set) var adShowing = false
    /// Posición del vídeo del navegador: va aparte para que solo se redibujen las barras de progreso.
    let browserProgress = PlaybackProgress()
    var currentTime: Double { browserProgress.elapsed }
    var duration: Double { browserProgress.duration }

    // MARK: Navegador y bloqueador
    @Published private(set) var canGoBack = false
    @Published private(set) var isLoading = false
    @Published private(set) var loadError: String?
    /// YouTube pide iniciar sesión ("confirma que no eres un bot"): sin cuenta no deja reproducir.
    @Published private(set) var needsSignIn = false
    @Published private(set) var blockerActive = false
    @Published private(set) var blockerEnabled: Bool
    @Published private(set) var aggressiveMode: Bool
    @Published private(set) var favorites: [YouTubeFavorite] = []
    /// Anuncios eliminados o saltados en esta sesión.
    @Published private(set) var adsBlocked = 0

    // MARK: Reproductor de la app
    /// videoId que el Player quiere sonando (nil = la página es del navegador).
    private(set) var nativeID: String?
    private var nativeItem: MediaItem?
    private var awaitingStart = false
    private var holdActive = false
    private var scriptsHold = false
    /// La página que se abre es una canción pedida en la app: se arranca en cuanto exista el vídeo.
    private var scriptsAutostart = false
    private var requestedAt = Date.distantPast
    private var endedHandledFor: String?
    private var errorReported = false
    private var rateAppliedFor: String?
    private var webEQPending = true
    private var videoLayout = false
    private var eqSilenceHandled = Date.distantPast
    /// Cuándo se le quitó el audio a la página por última vez (cambio a otra canción o fuente).
    private var silencedAt = Date.distantPast
    private var lastStraySilence = Date.distantPast
    private var lastUnmute = Date.distantPast

    private var pageVideoID = ""
    private var pagePlaying = false
    private var artworkURL: String?
    private var lastPublish = Date.distantPast
    private var autoplayUntil = Date.distantPast
    private var observations: [NSKeyValueObservation] = []
    private var lastPageBlocked = 0
    private var wasPlayingBeforeBackground = false
    private var metaAppliedFor: String?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private static let playScript = """
    (function(){window.__mpWant=true;var p=document.getElementById('movie_player');if(p&&p.playVideo){p.playVideo();}\
    var v=document.querySelector('video');if(v&&v.paused){var r=v.play();if(r&&r.catch){r.catch(function(){});}}})();
    """
    private static let pauseScript = """
    (function(){window.__mpUserPause=Date.now();window.__mpWant=false;var p=document.getElementById('movie_player');\
    if(p&&p.pauseVideo){p.pauseVideo();}var v=document.querySelector('video');if(v){v.pause();}})();
    """
    private static let releaseHold = """
    (function(){window.__mpHold=false;var v=document.querySelector('video');if(v&&!v.__mpAd){v.muted=false;v.__mpWasMuted=false;}\
    var p=document.getElementById('movie_player');try{if(p&&p.isMuted&&p.isMuted()&&p.unMute){p.unMute();}}catch(e){}})();
    """
    /// Quita el silencio que dejó la precarga (en el vídeo y en el reproductor de YouTube).
    private static let unmuteScript = """
    (function(){var v=document.querySelector('video');if(v&&!v.__mpAd){v.muted=false;v.__mpWasMuted=false;if(v.volume===0){v.volume=1;}}\
    var p=document.getElementById('movie_player');try{if(p&&p.isMuted&&p.isMuted()&&p.unMute){p.unMute();}}catch(e){}})();
    """
    private static let silenceScript = """
    (function(){window.__mpUserPause=Date.now();window.__mpWant=false;window.__mpHold=true;var p=document.getElementById('movie_player');\
    if(p&&p.pauseVideo){p.pauseVideo();}var v=document.querySelector('video');if(v){v.pause();}})();
    """
    private static let holdPause = """
    (function(){window.__mpWant=false;var v=document.querySelector('video');if(v){v.muted=true;v.pause();}\
    var p=document.getElementById('movie_player');if(p&&p.pauseVideo){p.pauseVideo();}})();
    """

    private override init() {
        blockerEnabled = UserDefaults.standard.object(forKey: "ytBlocker") as? Bool ?? true
        aggressiveMode = UserDefaults.standard.object(forKey: "ytAggressive2") as? Bool ?? true

        let ucc = WKUserContentController()
        let config = WKWebViewConfiguration()
        config.userContentController = ucc
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // Identificarse como Safari: YouTube sirve páginas rotas a navegadores que no reconoce.
        config.applicationNameForUserAgent = "Version/18.5 Mobile/15E148 Safari/604.1"

        contentController = ucc
        webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        super.init()

        ucc.add(WeakScriptHandler(self), name: "mp")
        webView.navigationDelegate = self
        observations = [
            webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { if self?.canGoBack != wv.canGoBack { self?.canGoBack = wv.canGoBack } }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { if self?.isLoading != wv.isLoading { self?.isLoading = wv.isLoading } }
            }
        ]
        loadFavorites()
        installScripts(hold: false)

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(appWillResignActive),
                       name: UIApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(appDidEnterBackground),
                       name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(appDidBecomeActive),
                       name: UIApplication.didBecomeActiveNotification, object: nil)

        // El bloqueador se compila antes de cargar la primera página.
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: AdBlockRules.identifier,
                                                                encodedContentRuleList: AdBlockRules.json) { [weak self] list, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let list {
                    self.ruleList = list
                } else {
                    print("Error compilando el bloqueador:", error ?? "desconocido")
                }
                self.applyRuleList()
                self.isReady = true
                let pending = self.pendingWhenReady
                self.pendingWhenReady = []
                pending.forEach { $0() }
            }
        }
    }

    private func whenReady(_ block: @escaping () -> Void) {
        if isReady { block() } else { pendingWhenReady.append(block) }
    }

    // MARK: - Ajustes del bloqueador

    func setBlocker(_ on: Bool) {
        blockerEnabled = on
        UserDefaults.standard.set(on, forKey: "ytBlocker")
        applyRuleList()
        installScripts(hold: false)
        webView.reload()
    }

    func setAggressive(_ on: Bool) {
        aggressiveMode = on
        UserDefaults.standard.set(on, forKey: "ytAggressive2")
        installScripts(hold: false)
        webView.reload()
    }

    private func applyRuleList() {
        contentController.removeAllContentRuleLists()
        if blockerEnabled, let ruleList { contentController.add(ruleList) }
        blockerActive = blockerEnabled && ruleList != nil
    }

    private func installScripts(hold: Bool, autostart: Bool = false) {
        scriptsHold = hold
        scriptsAutostart = autostart && !hold
        contentController.removeAllUserScripts()
        contentController.addUserScript(WKUserScript(source: YouTubeScripts.flag(blocking: blockerEnabled, hold: hold, autostart: autostart && !hold),
                                                     injectionTime: .atDocumentStart, forMainFrameOnly: true))
        contentController.addUserScript(WKUserScript(source: YouTubeScripts.core,
                                                     injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if blockerEnabled && aggressiveMode {
            contentController.addUserScript(WKUserScript(source: YouTubeScripts.aggressivePrune,
                                                         injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        contentController.addUserScript(WKUserScript(source: YouTubeScripts.documentEnd,
                                                     injectionTime: .atDocumentEnd, forMainFrameOnly: true))
    }

    // MARK: - Reproductor de la app

    func loadSong(_ item: MediaItem, autoplay: Bool, startAt: Double) {
        let id = item.ref
        guard YouTubeSearch.isValidID(id) else {
            Player.shared.backendFailed(.youtube, id: item.id, message: "Vídeo de YouTube no válido.")
            return
        }
        nativeID = id
        nativeItem = item
        requestedAt = Date()
        endedHandledFor = nil
        errorReported = false
        rateAppliedFor = nil
        awaitingStart = autoplay
        holdActive = !autoplay
        // Lo que se cargue a partir de ahora en la página ya no nace "en espera" (la precarga de Buscar
        // lo dejaba así y, si la página se recargaba, la canción volvía pausada y en silencio).
        if autoplay && scriptsHold { installScripts(hold: false) }
        if autoplay {
            DiagLog.shared.add("Cargando «\(item.title)»" + (isInBackground ? " con la pantalla bloqueada" : "")
                               + " · página: \(webView.url?.path ?? "ninguna")")
            if isInBackground { keepAwake(for: 25) }
        }
        lastWantTime = 0
        lastWantDuration = 0
        scheduleQueueSync()
        let start = max(0, Int(startAt))
        let method = autoplay ? "loadVideoById" : "cueVideoById"
        let release = autoplay ? Self.releaseHold : ""
        let playNow = autoplay ? "p.playVideo();" : ""

        whenReady { [weak self] in
            guard let self, self.nativeID == id else { return }
            // Si ya hay un reproductor cargado se cambia de canción sin recargar la página.
            let script = """
            (function(){\(release)var p=document.getElementById('movie_player');\
            if(!p||location.pathname!=='/watch'||!p.\(method))return 'no';\
            var cur='';try{cur=p.getVideoData().video_id;}catch(e){}\
            if(cur==='\(id)'&&p.seekTo){if(\(start)>0){p.seekTo(\(start),true);}\(playNow)return 'ok';}\
            p.\(method)({videoId:'\(id)',startSeconds:\(start)});return 'ok';})()
            """
            self.webView.evaluateJavaScript(script) { [weak self] result, _ in
                guard let self, self.nativeID == id else { return }
                DiagLog.shared.add((result as? String) == "ok"
                                   ? "Cambio de canción en la misma página"
                                   : "Se abre la página del vídeo")
                guard (result as? String) != "ok" else { return }
                // La página de ese vídeo aún está cargando: se arrancará al terminar.
                if self.webView.isLoading, self.webView.url?.absoluteString.contains("v=\(id)") == true {
                    if autoplay { self.autoplayUntil = Date().addingTimeInterval(25) }
                    return
                }
                self.loadWatchPage(id, hold: !autoplay, start: start)
            }
        }
        if autoplay { watchdog(id) }
    }

    /// Deja el reproductor preparado (en pausa y en silencio) para arrancar al instante.
    func prewarm(videoID id: String, startAt: Double) {
        guard YouTubeSearch.isValidID(id), AudioRouter.shared.active != .browser else { return }
        // Mientras suena otra cosa (música del iPhone…), cargar un vídeo aunque sea en pausa puede
        // quitarle el sonido un instante: no se precarga.
        if AudioRouter.shared.isPlaying && Player.shared.current?.kind != .youtube { return }
        whenReady { [weak self] in
            guard let self else { return }
            if self.webView.url?.path == "/watch" || self.webView.isLoading { return }
            if let want = self.nativeID, want != id { return }
            self.holdActive = true
            self.loadWatchPage(id, hold: true, start: Int(startAt))
        }
    }

    func stopBackend() {
        guard nativeID != nil else { return }
        metaAppliedFor = nil
        js("window.__mpSetMeta && window.__mpSetMeta(null);")
        nativeID = nil
        nativeItem = nil
        awaitingStart = false
        holdActive = false
        loadGeneration += 1
        silencePage()
        scheduleQueueSync()
    }

    /// La página deja de tener el audio: se pausa, queda "en espera" (si arranca sola se
    /// silencia) y se cancela cualquier arranque pendiente. Un toque del usuario la libera.
    private func silencePage() {
        silencedAt = Date()
        autoplayUntil = .distantPast
        wasPlayingBeforeBackground = false
        if isPlaying { isPlaying = false }
        js(Self.silenceScript)
    }

    /// La página se ha puesto a sonar sola mientras suena otra cosa.
    private func silenceStrayPlayback() {
        guard Date().timeIntervalSince(lastStraySilence) > 0.8 else { return }
        lastStraySilence = Date()
        js(Self.silenceScript)
    }

    func pauseBackend() {
        awaitingStart = false
        wasPlayingBeforeBackground = false
        autoplayUntil = .distantPast
        js(Self.pauseScript)
    }

    func resumeBackend() {
        guard let id = nativeID, let item = nativeItem else { return }
        holdActive = false
        if pageVideoID != id {
            loadSong(item, autoplay: true, startAt: Player.shared.elapsed)
            return
        }
        js(Self.releaseHold + Self.playScript)
    }

    private var seekGeneration = 0

    func seekBackend(to s: Double) {
        guard s.isFinite else { return }
        DiagLog.shared.add(String(format: "Mover la canción a %.0f s", s))
        keepAwake(for: 15)
        // Gana siempre la última orden: si un movimiento anterior termina después (p. ej. mover la barra
        // y pulsar Anterior enseguida), al acabar se corrige a la posición pedida en último lugar.
        js("(function(){window.__mpSeekTarget=\(s);var v=document.querySelector('video');" +
           "if(v){v.addEventListener('seeked',function(){var tg=window.__mpSeekTarget;" +
           "if(typeof tg==='number'&&Math.abs(v.currentTime-tg)>1.5){v.currentTime=tg;}},{once:true});}" +
           "var p=document.getElementById('movie_player');if(p&&p.seekTo){p.seekTo(\(s),true);}" +
           "else if(v){v.currentTime=\(s);}})();")
        verifySeek(to: s, id: nativeID)
    }

    /// Si a los 2,5 s el vídeo no se ha movido (YouTube no atendió la orden), se mueve el vídeo directamente.
    private func verifySeek(to s: Double, id: String?) {
        // Solo se comprueba la última orden: si después se movió otra vez (p. ej. Anterior vuelve al
        // principio), la comprobación de la anterior no debe devolver la canción a donde estaba.
        seekGeneration += 1
        let gen = seekGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, self.nativeID == id, self.seekGeneration == gen else { return }
            self.webView.evaluateJavaScript("(function(){var v=document.querySelector('video');return v?v.currentTime:-1;})()") { [weak self] value, _ in
                guard let self, self.nativeID == id, self.seekGeneration == gen else { return }
                let t = (value as? Double) ?? (value as? NSNumber)?.doubleValue ?? -1
                guard t >= 0, abs(t - s) > 4 else {
                    DiagLog.shared.add(String(format: "La canción está en %.0f s", t))
                    return
                }
                DiagLog.shared.add(String(format: "Sigue en %.0f s: se mueve el vídeo directamente", t))
                self.keepAwake(for: 15)
                self.js("(function(){var v=document.querySelector('video');if(v){v.currentTime=\(s);}})();")
            }
        }
    }

    // MARK: - Pantalla bloqueada: la página conoce la cola

    /// Lo último que se mandó a la página como window.__mpQueue (se reinicia al cargar otra página).
    private var lastQueueJSON = ""
    private var queueSyncPending = false
    /// Canción que la página cargó ella sola (Siguiente/Anterior) y cuándo.
    private var pageLoadedID = ""
    private var pageHandledAt = Date.distantPast
    /// Último punto conocido de la canción pedida (para saber si YouTube cambió de vídeo al acabar).
    private var lastWantTime: Double = 0
    private var lastWantDuration: Double = 0

    /// Se junta en una sola actualización todo lo que cambie la cola en el mismo momento.
    func scheduleQueueSync() {
        guard !queueSyncPending else { return }
        queueSyncPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.queueSyncPending = false
            self.syncPageQueue()
        }
    }

    /// Le dice a la página qué canciones de YouTube van antes y después de la actual, para que
    /// Siguiente/Anterior de la pantalla bloqueada funcionen aunque la app esté dormida.
    func syncPageQueue() {
        var queue: [String: Any]?
        if AudioRouter.shared.active == .browser {
            queue = ["app": false]
        } else if let id = nativeID, Player.shared.current?.ref == id {
            let n = Player.shared.pageNeighbors
            var q: [String: Any] = ["app": true, "restart": n.restart]
            if let next = n.next { q["next"] = pageEntry(next) }
            if let prev = n.prev { q["prev"] = pageEntry(prev) }
            queue = q
        }
        var json = "null"
        if let queue, let data = try? JSONSerialization.data(withJSONObject: queue, options: [.sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            json = text
        }
        guard json != lastQueueJSON else { return }
        lastQueueJSON = json
        js("window.__mpQueue = \(json);")
    }

    private func pageEntry(_ item: MediaItem) -> [String: Any] {
        ["id": item.ref,
         "meta": ["title": item.title, "artist": item.artist, "album": item.album, "artwork": item.artwork]]
    }

    // MARK: - Canción o vídeo (pestaña YouTube)

    /// En modo Canción la pestaña YouTube muestra la carátula en lugar del vídeo (como YouTube Music).
    private(set) var audioOnly = !UserDefaults.standard.bool(forKey: "videoMode")

    func setAudioOnly(_ on: Bool) {
        audioOnly = on
        applyAudioOnly()
    }

    private func applyAudioOnly() {
        js("window.__mpAudioOnly && window.__mpAudioOnly(\(audioOnly));")
    }

    // MARK: - Pantalla bloqueada: mantener la página despierta

    /// Con la pantalla bloqueada iOS puede dormir la app y la página de YouTube en cuanto deja de
    /// sonar. Play y pausa son instantáneos, pero pasar de canción o mover la barra necesita que
    /// YouTube siga trabajando unos segundos (descargar otra canción u otro punto): durante ese rato
    /// la app pide tiempo a iOS y le hace a la página una pregunta corta cada segundo.
    /// (Sin callAsyncJavaScript: es de una biblioteca de WebKit que no está en todos los iOS y la app no abría.)
    private var loadGeneration = 0
    private var awakeUntil = Date.distantPast
    private var awakeRunning = false
    private var awakeTask: UIBackgroundTaskIdentifier = .invalid
    private(set) var awakeTicks = 0
    /// Solo para las pruebas: se comporta como con la pantalla bloqueada.
    var simulateBackgroundForTesting = false

    var isInBackground: Bool {
        simulateBackgroundForTesting || UIApplication.shared.applicationState != .active
    }

    private var youtubeInUse: Bool {
        switch AudioRouter.shared.active {
        case .browser: return true
        case .player: return nativeID != nil
        case .spotify: return false
        }
    }

    /// Mantiene la página despierta al menos `seconds` (tras una orden de la pantalla bloqueada).
    func keepAwake(for seconds: TimeInterval) {
        awakeUntil = max(awakeUntil, Date().addingTimeInterval(seconds))
        guard isInBackground, youtubeInUse else { return }
        if awakeTask == .invalid {
            awakeTask = UIApplication.shared.beginBackgroundTask(withName: "PrismaLockScreen") { [weak self] in
                self?.endAwakeTask()
            }
        }
        pumpAwake()
    }

    private func pumpAwake() {
        guard !awakeRunning else { return }
        guard isInBackground, youtubeInUse, Date() < awakeUntil || awaitingStart else {
            endAwakeTask()
            return
        }
        awakeRunning = true
        let started = Date()
        webView.evaluateJavaScript("1") { [weak self] _, _ in
            guard let self else { return }
            self.awakeTicks += 1
            let took = Date().timeIntervalSince(started)
            if took > 3 { DiagLog.shared.add(String(format: "La página estuvo dormida %.1f s", took)) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                self.awakeRunning = false
                self.pumpAwake()
            }
        }
    }

    private func endAwakeTask() {
        guard awakeTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(awakeTask)
        awakeTask = .invalid
    }

    /// Velocidad de reproducción (la elegida en Sonido).
    func applyRate() {
        guard nativeID != nil else { return }
        let r = AudioEffects.shared.speed
        js("(function(){var r=\(r);var p=document.getElementById('movie_player');" +
           "if(p&&p.setPlaybackRate){try{p.setPlaybackRate(r);}catch(e){}}" +
           "var v=document.querySelector('video');if(v&&!v.__mpAd){v.playbackRate=r;}})();")
    }

    /// Ecualizador dentro de la página (experimental, Web Audio).
    func applyWebEQ() {
        let cfg = AudioEffects.shared.webSettingsJSON ?? "null"
        js("window.__mpEQ ? window.__mpEQ(\(cfg)) : 'none';")
    }

    /// Modo vídeo: la página muestra solo el reproductor, a pantalla completa.
    func setVideoLayout(_ on: Bool) {
        videoLayout = on
        js("document.documentElement.classList.toggle('mp-video', \(on));")
    }

    /// Estado interno resumido (para los registros de las pruebas).
    var debugSummary: String {
        "native=\(nativeID ?? "-") page=\(pageVideoID.isEmpty ? "-" : pageVideoID) pagePlaying=\(pagePlaying) " +
        "hold=\(holdActive) scriptsHold=\(scriptsHold) awaiting=\(awaitingStart) autoplay=\(Date() < autoplayUntil) " +
        "ad=\(adShowing) loading=\(webView.isLoading) url=\(webView.url?.absoluteString ?? "-")"
    }

    /// El usuario toca la página (pestaña YouTube o modo vídeo): deja de estar "en espera".
    func releaseHoldForUser() {
        // Las páginas que se abran desde ahora tampoco nacen "en espera" (antes, tras la precarga de
        // Buscar o de la pestaña Música, cada vídeo abierto en Explorar empezaba pausado y mudo).
        if scriptsHold || scriptsAutostart {
            DiagLog.shared.add("Explorar: se quita la espera de la precarga")
            installScripts(hold: false)
        }
        guard holdActive else { return }
        holdActive = false
        if nativeID != nil && !Player.shared.isPlaying {
            // Canción precargada que aún no se ha pedido: la página pasa a ser del navegador.
            nativeID = nil
            nativeItem = nil
            awaitingStart = false
        }
        // Quita también el silencio interno de YouTube, no solo el del vídeo: si no, suena mudo.
        js(Self.releaseHold)
    }

    private func loadWatchPage(_ id: String, hold: Bool, start: Int) {
        guard YouTubeSearch.isValidID(id) else { return }
        var s = "https://m.youtube.com/watch?v=\(id)"
        if start > 0 { s += "&t=\(start)s" }
        guard let url = URL(string: s) else { return }
        whenReady { [weak self] in
            guard let self else { return }
            if self.scriptsHold != hold || self.scriptsAutostart == hold { self.installScripts(hold: hold, autostart: !hold) }
            self.autoplayUntil = hold ? .distantPast : Date().addingTimeInterval(25)
            if self.loadError != nil { self.loadError = nil }
            self.webEQPending = true
            self.webView.load(URLRequest(url: url))
        }
    }

    /// Si YouTube no arranca, se insiste y, al final, se explica qué pasa.
    private func watchdog(_ id: String) {
        // Cada carga tiene su número: las comprobaciones de una carga anterior (aunque sea la misma
        // canción, p. ej. tras parar y volver a ponerla) ya no actúan.
        loadGeneration += 1
        let gen = loadGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, self.loadGeneration == gen, self.nativeID == id, self.awaitingStart,
                  self.pageVideoID == id else { return }
            DiagLog.shared.add("A los 2,5 s aún no suena: se insiste · \(self.debugSummary)")
            self.js(Self.releaseHold + Self.playScript)
        }
        // Con la pantalla bloqueada no se espera tanto: si la página no cambió de canción, se carga entera.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.loadGeneration == gen, self.isInBackground, self.nativeID == id,
                  self.awaitingStart, self.pageVideoID != id else { return }
            DiagLog.shared.add("La página no cambió de canción en 5 s: se carga la página del vídeo")
            self.keepAwake(for: 25)
            self.loadWatchPage(id, hold: false, start: 0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.loadGeneration == gen, self.nativeID == id, self.awaitingStart else { return }
            DiagLog.shared.add("A los 10 s aún no suena · \(self.debugSummary)")
            if self.pageVideoID == id {
                self.js(Self.releaseHold + Self.playScript)
            } else {
                self.loadWatchPage(id, hold: false, start: 0)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 24) { [weak self] in
            guard let self, self.loadGeneration == gen, self.nativeID == id, self.awaitingStart,
                  let item = self.nativeItem else { return }
            self.awaitingStart = false
            self.errorReported = true
            DiagLog.shared.add("A los 24 s no sonó: se avisa del error · \(self.debugSummary)")
            Player.shared.backendFailed(.youtube, id: item.id,
                                        message: "YouTube no empezó a reproducir. Comprueba la conexión o prueba otra canción. "
                                            + "Si se repite, abre Ajustes → Registro de diagnóstico y cópialo.")
        }
    }

    static let signInURL = "https://accounts.google.com/ServiceLogin?service=youtube&hl=es&continue=https%3A%2F%2Fm.youtube.com%2F"

    static func isBotCheck(_ pageError: String) -> Bool {
        let lower = pageError.lowercased()
        return lower.contains("bot") || lower.contains("inicia sesión") || lower.contains("sign in")
    }

    /// Error que muestra la página: aviso claro y, si YouTube pide cuenta, el botón para iniciar sesión.
    private func reportPageError(_ pageError: String, item: MediaItem) {
        if Self.isBotCheck(pageError) {
            needsSignIn = true
            js(Self.pauseScript)   // la página quedaría "sonando" en 0:00
        }
        Player.shared.backendFailed(.youtube, id: item.id, message: Self.friendlyError(pageError))
    }

    /// Abre el inicio de sesión de YouTube (lo hace el usuario en la página de Google; queda guardado).
    func openSignIn() {
        DiagLog.shared.add("Se abre el inicio de sesión de YouTube")
        load(urlString: Self.signInURL)
    }

    /// Mensaje claro para los errores que muestra la página de YouTube.
    static func friendlyError(_ pageError: String) -> String {
        DiagLog.shared.add("Error de la página de YouTube: \(pageError)")
        let lower = pageError.lowercased()
        if isBotCheck(pageError) {
            return "YouTube pide iniciar sesión para confirmar que no eres un robot. "
                + "Toca «Iniciar sesión» en la pestaña YouTube (o ve a YouTube → Explorar) y entra con tu cuenta de Google: "
                + "solo hace falta una vez."
        }
        if lower.contains("unavailable") || lower.contains("no está disponible") || lower.contains("no disponible") {
            return "Ese vídeo no está disponible. Prueba con otra versión de la canción."
        }
        return "YouTube: \(pageError)"
    }

    // MARK: - Navegador

    func load(_ home: Home) { load(urlString: home.rawValue) }

    func load(urlString: String, autoplay: Bool = false) {
        guard let url = URL(string: urlString) else { return }
        if nativeID != nil {
            nativeID = nil
            nativeItem = nil
            awaitingStart = false
            AudioRouter.shared.activate(.browser)
        }
        holdActive = false
        whenReady { [weak self] in
            guard let self else { return }
            if self.scriptsHold || self.scriptsAutostart { self.installScripts(hold: false) }
            if autoplay {
                self.autoplayUntil = Date().addingTimeInterval(25)
                AudioRouter.shared.activate(.browser)
            }
            if self.loadError != nil { self.loadError = nil }
            self.webView.load(URLRequest(url: url))
        }
    }

    /// La pestaña YouTube se abre por primera vez.
    func loadHomeIfNeeded() {
        whenReady { [weak self] in
            guard let self, self.webView.url == nil, !self.webView.isLoading,
                  let url = URL(string: Home.youtube.rawValue) else { return }
            self.webView.load(URLRequest(url: url))
        }
    }

    func goBack() { webView.goBack() }

    func reload() {
        if loadError != nil { loadError = nil }
        if webView.url == nil { loadHomeIfNeeded() } else { webView.reload() }
    }

    /// Otro motor toma el audio (reproductor de la app o Spotify).
    func pauseBrowserVideo() {
        guard nativeID == nil else { return }
        silencePage()
    }

    func browserPlay() { js(Self.releaseHold + Self.playScript) }
    func browserPause() {
        wasPlayingBeforeBackground = false
        autoplayUntil = .distantPast
        js(Self.pauseScript)
    }
    func browserNext() { js("window.__mpAction && window.__mpAction('nexttrack');") }
    func browserPrevious() { js("window.__mpAction && window.__mpAction('previoustrack');") }

    func browserSeek(to s: Double) {
        guard s.isFinite else { return }
        DiagLog.shared.add(String(format: "Mover el vídeo a %.0f s (navegador)", s))
        keepAwake(for: 15)
        js("(function(){var v=document.querySelector('video');if(v){v.currentTime=\(s);}})();")
        browserProgress.update(elapsed: s, duration: duration)
    }

    private func js(_ source: String) {
        webView.evaluateJavaScript(source, completionHandler: nil)
    }

    // MARK: - Favoritos del navegador

    func addCurrentToFavorites() {
        guard let url = webView.url?.absoluteString else { return }
        let name = title.isEmpty ? (webView.title ?? url) : title
        guard !favorites.contains(where: { $0.url == url }) else { return }
        favorites.insert(YouTubeFavorite(title: name, url: url), at: 0)
        saveFavorites()
        AppState.shared.toast("Guardado en favoritos del navegador")
    }

    func removeFavorites(at offsets: IndexSet) {
        favorites.remove(atOffsets: offsets)
        saveFavorites()
    }

    /// Lo que se ve en el navegador, como canción (para añadirlo a una playlist).
    var browserItem: MediaItem? {
        guard let url = webView.url, url.path == "/watch",
              let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "v" })?.value,
              YouTubeSearch.isValidID(id) else { return nil }
        let name = title.isEmpty ? (webView.title ?? "Vídeo de YouTube") : title
        return MediaItem(kind: .youtube, ref: id, title: name, artist: artist,
                         duration: duration, artwork: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
    }

    private func loadFavorites() {
        guard let data = UserDefaults.standard.data(forKey: "ytFavorites"),
              let list = try? JSONDecoder().decode([YouTubeFavorite].self, from: data) else { return }
        favorites = list
    }

    private func saveFavorites() {
        UserDefaults.standard.set(try? JSONEncoder().encode(favorites), forKey: "ytFavorites")
    }

    // MARK: - Estado que envía la página

    func receive(_ body: [String: Any]) {
        if let action = body["remote"] as? String {
            handleRemote(action, body: body)
            return
        }
        // Tiempos de carga de la página (para el registro de diagnóstico).
        if let stage = body["stage"] as? String {
            if nativeID != nil {
                let names = ["dom": "página lista", "video": "vídeo creado", "sonando": "arranca"]
                DiagLog.shared.add(String(format: "Carga: %@ a los %.1f s", names[stage] ?? stage,
                                          Date().timeIntervalSince(requestedAt)))
            }
            return
        }
        // "Sin pausa" pero clavado en 0:00 sin datos no cuenta como sonando (aviso de YouTube, etc.).
        let playing = !(body["paused"] as? Bool ?? true) && !(body["stalled"] as? Bool ?? false)
        let vid = body["vid"] as? String ?? ""
        let ended = body["ended"] as? Bool ?? false
        let pageError = (body["error"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let t = body["currentTime"] as? Double ?? 0
        let d = body["duration"] as? Double ?? 0
        let ad = body["ad"] as? Bool ?? false
        let userTouched = body["gesture"] as? Bool ?? false
        pageVideoID = vid
        pagePlaying = playing
        if ad != adShowing { adShowing = ad }

        // Contador de anuncios: el valor de la página se reinicia al cargar otra página.
        let pageBlocked = body["blocked"] as? Int ?? 0
        if pageBlocked < lastPageBlocked { lastPageBlocked = 0 }
        if pageBlocked > lastPageBlocked {
            adsBlocked += pageBlocked - lastPageBlocked
            lastPageBlocked = pageBlocked
        }

        if body["eqSilent"] as? Bool == true { handleEQSilence(at: t) }
        if holdActive && body["hold"] as? Bool == false { holdActive = false }

        // Reproductor precargado: no debe sonar hasta que se pida.
        if holdActive {
            if playing { js(Self.holdPause) }
            return
        }

        if let want = nativeID, let item = nativeItem {
            if vid == want {
                if !ad { lastWantTime = t; lastWantDuration = d }
                Player.shared.backendTime(.youtube, id: item.id, elapsed: t, duration: ad ? 0 : d)
                if playing && !ad {
                    if awaitingStart {
                        DiagLog.shared.add(String(format: "Suena «%@» (tardó %.1f s)", item.title,
                                                  Date().timeIntervalSince(requestedAt)))
                    }
                    awaitingStart = false
                    applyPerVideoSettings(want)
                    applyNowPlayingMetadata(item)
                    if body["muted"] as? Bool == true, !userTouched,
                       Date().timeIntervalSince(lastUnmute) > 1 {
                        lastUnmute = Date()
                        js(Self.unmuteScript)
                    }
                }
                Player.shared.backendState(.youtube, id: item.id, playing: playing && !ad,
                                           buffering: awaitingStart || ad)
                if ended && !ad && endedHandledFor != want {
                    endedHandledFor = want
                    Player.shared.backendFinished(.youtube, id: item.id)
                    return
                }
                if playing && !ad && needsSignIn { needsSignIn = false }
                if !pageError.isEmpty && !errorReported {
                    errorReported = true
                    awaitingStart = false
                    reportPageError(pageError, item: item)
                }
            } else if playing && !vid.isEmpty && !awaitingStart {
                let touchedAt = (body["gestureAt"] as? Double ?? 0) / 1000
                let justTouched = Date().timeIntervalSince1970 - touchedAt < 3
                let nearEnd = lastWantDuration > 30 && lastWantTime > lastWantDuration - 5
                if vid == pageLoadedID, Date().timeIntervalSince(pageHandledAt) < 15 {
                    // La página acaba de cambiar de canción (pantalla bloqueada) y la app se está poniendo al día.
                } else if userTouched && !isInBackground && (justTouched || !nearEnd) {
                    // El usuario abrió otro vídeo en la página: pasa a modo navegador.
                    nativeID = nil
                    nativeItem = nil
                    AudioRouter.shared.activate(.browser)
                } else if nearEnd && endedHandledFor != want {
                    // YouTube pasó solo a un vídeo recomendado al acabar la canción: sigue la cola de la app
                    // (antes se quedaba sonando "otra canción" o en pausa).
                    DiagLog.shared.add("YouTube puso otro vídeo al acabar la canción: sigue la cola de Prisma")
                    endedHandledFor = want
                    js(Self.pauseScript)
                    Player.shared.backendFinished(.youtube, id: item.id)
                    return
                } else {
                    // Reproducción automática de YouTube: la cola la decide la app.
                    js(Self.pauseScript)
                }
            } else if !pageError.isEmpty && awaitingStart && !errorReported,
                      Date().timeIntervalSince(requestedAt) > 3 {
                errorReported = true
                awaitingStart = false
                reportPageError(pageError, item: item)
            }
            return
        }

        // Modo navegador. Si suena otra cosa (canción del iPhone, Spotify…), la página solo
        // puede quedarse con el audio si el usuario la ha tocado después de que se silenciara
        // o si se abrió un vídeo a propósito. Así no la "secuestran" los informes atrasados,
        // la carga de una página pendiente, los anuncios ni las vistas previas.
        if playing && AudioRouter.shared.active != .browser {
            let muted = body["muted"] as? Bool ?? false
            let touchedAt = (body["gestureAt"] as? Double ?? 0) / 1000
            let asked = Date() < autoplayUntil || touchedAt > silencedAt.timeIntervalSince1970
            let audible = !muted || ad
            guard asked && audible else {
                if audible { silenceStrayPlayback() }
                return
            }
            AudioRouter.shared.activate(.browser)
        }

        let wasPlaying = isPlaying
        let oldTitle = title
        let newTitle = body["title"] as? String ?? ""
        let newArtist = body["artist"] as? String ?? ""
        if newTitle != title { title = newTitle }
        if newArtist != artist { artist = newArtist }
        if playing != isPlaying { isPlaying = playing }
        browserProgress.update(elapsed: t, duration: d)
        if let art = body["artwork"] as? String, !art.isEmpty, art != artworkURL {
            artworkURL = art
            fetchArtwork(art)
        }
        trackBrowserListening(vid: vid, playing: playing, ad: ad, duration: d)
        if AudioRouter.shared.active == .browser,
           isPlaying != wasPlaying || title != oldTitle || Date().timeIntervalSince(lastPublish) > 5 {
            publishBrowserNowPlaying()
        }
    }

    // MARK: - Lo que se escucha en el navegador va al historial y a las estadísticas

    private var listenID: String?
    private var listened: Double = 0
    private var lastListenTick = Date()
    private var listenRecorded = false
    private var listenCounted = false

    private func trackBrowserListening(vid: String, playing: Bool, ad: Bool, duration: Double) {
        let now = Date()
        let delta = min(max(now.timeIntervalSince(lastListenTick), 0), 1)
        lastListenTick = now
        guard playing, !ad, YouTubeSearch.isValidID(vid) else { return }
        if vid != listenID {
            listenID = vid
            listened = 0
            listenRecorded = false
            listenCounted = false
            return
        }
        listened += delta
        // Unos segundos de margen para que la página haya actualizado título y artista.
        guard listened >= 6, let item = listenItem(vid: vid, duration: duration) else { return }
        let library = UserLibrary.shared
        library.addListening(delta, for: item)
        if !listenRecorded {
            listenRecorded = true
            library.addRecent(item)
        }
        if !listenCounted && (listened >= 30 || (duration > 0 && listened >= duration * 0.5)) {
            listenCounted = true
            library.countPlay(item)
        }
        if now.timeIntervalSince(lastListenSave) > 20 {
            lastListenSave = now
            library.saveStatsIfNeeded()
        }
    }

    private var lastListenSave = Date()

    private func listenItem(vid: String, duration: Double) -> MediaItem? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let channel = artist.replacingOccurrences(of: " - Topic", with: "")
        return MediaItem(kind: .youtube, ref: vid, title: name, artist: channel,
                         duration: duration.isFinite ? duration : 0,
                         artwork: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg")
    }

    /// La pantalla bloqueada muestra el título y la carátula de la app aunque los controles
    /// los tenga la página (WebKit).
    private func applyNowPlayingMetadata(_ item: MediaItem) {
        guard metaAppliedFor != item.id else { return }
        metaAppliedFor = item.id
        var title = item.title
        #if DEBUG
        if UITestHooks.value("-mpScenario") != nil { title = "[web] " + title }
        #endif
        let meta: [String: String] = ["title": title, "artist": item.artist, "album": item.album,
                                      "artwork": item.artwork]
        guard let data = try? JSONSerialization.data(withJSONObject: meta),
              let json = String(data: data, encoding: .utf8) else { return }
        js("window.__mpSetMeta && window.__mpSetMeta(\(json));")
    }

    private func applyPerVideoSettings(_ id: String) {
        if rateAppliedFor != id {
            rateAppliedFor = id
            if AudioEffects.shared.speed != 1 { applyRate() }
        }
        if webEQPending {
            webEQPending = false
            applyWebEQ()
        }
    }

    private func handleEQSilence(at t: Double) {
        guard AudioEffects.shared.webEQ, Date().timeIntervalSince(eqSilenceHandled) > 30 else { return }
        eqSilenceHandled = Date()
        AudioEffects.shared.webEQ = false
        AppState.shared.toast("El ecualizador no es compatible con este vídeo: se ha desactivado en YouTube")
        if let id = nativeID {
            awaitingStart = true
            loadWatchPage(id, hold: false, start: Int(t))
        }
    }

    private func publishBrowserNowPlaying() {
        guard !adShowing, !title.isEmpty else { return }
        NowPlayingAnchor.shared.setActive(isPlaying)
        AudioRouter.shared.refreshFeedback()
        lastPublish = Date()
        NowPlaying.publish(title: title, artist: artist, album: nil,
                           duration: duration, elapsed: currentTime,
                           isPlaying: isPlaying, artwork: artwork)
    }

    private func fetchArtwork(_ s: String) {
        guard let url = URL(string: s) else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = UIImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self, self.artworkURL == s else { return }
                self.artwork = image
                if AudioRouter.shared.active == .browser { self.publishBrowserNowPlaying() }
            }
        }.resume()
    }

    // MARK: - Segundo plano / pantalla bloqueada

    /// Botones de la pantalla bloqueada, auriculares o CarPlay que iOS entrega a la página
    /// (WebKit) en lugar de a la app: se aplican igual que si los recibiera la app, así
    /// la pausa es una pausa de verdad y no se confunde con la que hace iOS al bloquear.
    private func handleRemote(_ action: String, body: [String: Any]) {
        let router = AudioRouter.shared
        let time = (body["time"] as? Double) ?? (body["time"] as? NSNumber)?.doubleValue
        let handled = body["handled"] as? String
        let sentAt = ((body["at"] as? Double) ?? (body["at"] as? NSNumber)?.doubleValue ?? 0) / 1000
        let delay = sentAt > 0 ? Date().timeIntervalSince1970 - sentAt : 0
        var line = "Botón de la pantalla bloqueada: \(action)"
        if let time { line += String(format: " %.0f s", time) }
        if let handled { line += " · hecho en la página (\(handled))" }
        if let failed = body["failed"] as? String { line += " · error en la página: \(failed)" }
        if delay > 1 { line += String(format: " · llegó %.1f s tarde", delay) }
        DiagLog.shared.add(line + " · motor \(router.active)")
        keepAwake(for: 20)
        lastQueueJSON = ""

        if let handled {
            pageHandledAt = Date()
            switch (action, handled) {
            case ("seekto", _), (_, "restart"):
                let t = handled == "restart" ? 0 : (time ?? 0)
                seekGeneration += 1   // anula la comprobación de una orden anterior de la barra
                if router.active == .browser {
                    browserProgress.update(elapsed: t, duration: duration)
                } else {
                    Player.shared.notePageSeek(to: t)
                }
            case (_, "page"):
                break
            default:
                pageLoadedID = handled
                Player.shared.followPageTrack(ref: handled, forward: action == "nexttrack")
            }
            scheduleQueueSync()
            return
        }
        // Una orden que llega con mucho retraso (la app estaba dormida) ya no vale: hacerla ahora
        // cambiaría de canción o de punto cuando el usuario ya no lo espera.
        if delay > 8, action != "pause", action != "stop" {
            DiagLog.shared.add("Orden descartada por llegar tarde")
            return
        }
        handleRemoteCommand(action, time: time)
    }

    private func handleRemoteCommand(_ action: String, time: Double?) {
        let router = AudioRouter.shared
        switch action {
        case "pause", "stop": router.pause()
        case "play": router.play()
        case "nexttrack": router.next()
        case "previoustrack": router.previous()
        case "seekto": if let time, time.isFinite { router.seek(to: time) }
        default: break
        }
    }

    /// Llamada, Siri, alarma…: mientras dure, la página no debe reanudarse sola.
    /// Lo que dice la página: si el vídeo está sonando ahora mismo.
    var pageIsPlaying: Bool { pagePlaying }

    /// Si la página quedó parada sin que el usuario pausara (salida de la app, aviso falso), sigue.
    func resumeIfStopped() {
        guard youtubeInUse else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        js(YouTubeScripts.resumeIfPaused)
    }

    func setInterrupted(_ on: Bool) {
        // El reintento al salir de la app ya respeta window.__mpInterrupted: no se cancela aquí
        // (si la interrupción resulta falsa, la canción sigue sin cortes).
        js("window.__mpInterrupted = \(on ? "true" : "false");")
    }

    @objc private func appWillResignActive() {
        let engine = AudioRouter.shared.active
        wasPlayingBeforeBackground = pagePlaying &&
            ((engine == .player && nativeID != nil) || engine == .browser)
        js("window.__mpBackground = true;")
        DiagLog.shared.add("Pantalla bloqueada o app en segundo plano (YouTube sonando: \(wasPlayingBeforeBackground))")
    }

    @objc private func appDidBecomeActive() {
        js("window.__mpBackground = false;")
        DiagLog.shared.add("App abierta")
        endBackgroundTask()
    }

    /// iOS pausa los vídeos web al bloquear la pantalla: se reanudan varias veces
    /// durante los primeros segundos, con tiempo extra de ejecución en segundo plano.
    @objc private func appDidEnterBackground() {
        pumpAwake()
        guard wasPlayingBeforeBackground else { return }
        endBackgroundTask()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "YouTubeResume") { [weak self] in
            self?.endBackgroundTask()
        }
        for delay in [0.1, 0.3, 0.6, 0.9, 1.4, 1.8, 3.0, 4.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.wasPlayingBeforeBackground else { return }
                try? AVAudioSession.sharedInstance().setActive(true)
                self.js(YouTubeScripts.resumeIfPaused)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.endBackgroundTask() }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    fileprivate func handleNavigationError(_ error: Error) {
        let ns = error as NSError
        // Cancelaciones normales, enlaces a la app de YouTube / App Store, etc.
        if ns.domain == NSURLErrorDomain && [NSURLErrorCancelled, NSURLErrorUnsupportedURL].contains(ns.code) { return }
        if ns.domain == "WebKitErrorDomain" && [101, 102, 204].contains(ns.code) { return }
        DiagLog.shared.add("No cargó la página de YouTube: \(ns.localizedDescription) (\(ns.domain) \(ns.code))")
        loadError = ns.localizedDescription
        if nativeID != nil && awaitingStart, let item = nativeItem {
            awaitingStart = false
            errorReported = true
            Player.shared.backendFailed(.youtube, id: item.id,
                                        message: "Sin conexión con YouTube: \(ns.localizedDescription)")
        }
    }

    fileprivate func pageFinishedLoading() {
        if loadError != nil { loadError = nil }
        if videoLayout { setVideoLayout(true) }
        applyAudioOnly()
        // Página nueva: no sabe nada de la cola todavía.
        lastQueueJSON = ""
        syncPageQueue()
        guard Date() < autoplayUntil else { return }
        // Da tiempo al reproductor de YouTube a inicializarse y lo arranca.
        for delay in [0.6, 1.6, 3.0, 5.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, Date() < self.autoplayUntil, !self.pagePlaying else { return }
                self.js(Self.releaseHold + Self.playScript)
            }
        }
    }
}

extension YouTubeController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if loadError != nil { loadError = nil }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageFinishedLoading()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}

/// Evita el ciclo de retención WKUserContentController -> handler.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: YouTubeController?
    init(_ target: YouTubeController) { self.target = target }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        target?.receive(body)
    }
}
