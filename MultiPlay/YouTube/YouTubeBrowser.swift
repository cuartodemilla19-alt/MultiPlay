import AVFoundation
import UIKit
import WebKit

/// Qué está sonando ahora: la música guardada o YouTube (lo último que se puso en marcha).
final class Activity: ObservableObject {
    enum Source { case local, youtube }
    static let shared = Activity()
    @Published var source: Source?
}

/// YouTube dentro de la app, como en Brave: la web de YouTube de siempre (buscas, tocas y suena al
/// momento, con sus propios controles), con los anuncios bloqueados y sin pararse al bloquear el móvil.
final class YouTubeBrowser: NSObject, ObservableObject {
    static let shared = YouTubeBrowser()
    static let home = URL(string: "https://m.youtube.com/")!

    @Published private(set) var isPlaying = false
    @Published private(set) var title = ""
    @Published private(set) var canGoBack = false
    @Published private(set) var progress: Double = 1
    @Published private(set) var adsSkipped = 0
    @Published private(set) var blockerActive = false

    let webView: WKWebView
    private var userPaused = false
    private var playingWhenLeaving = false
    private var resumeAfterInterruption = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var observations: [NSKeyValueObservation] = []
    private var started = false

    private override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsPictureInPictureMediaPlayback = false
        config.allowsAirPlayForMediaPlayback = true
        // Se presenta como Safari: YouTube sirve su web móvil completa.
        config.applicationNameForUserAgent = "Version/18.0 Mobile/15E148 Safari/604.1"
        config.websiteDataStore = .default()
        let content = WKUserContentController()
        content.addUserScript(WKUserScript(source: PageScripts.atStart, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController = content
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()

        content.add(WeakHandler(self), name: "prisma")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.contentInsetAdjustmentBehavior = .never

        observations = [
            webView.observe(\.canGoBack, options: [.new]) { [weak self] web, _ in
                DispatchQueue.main.async { self?.canGoBack = web.canGoBack }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] web, _ in
                DispatchQueue.main.async { self?.progress = web.estimatedProgress }
            }
        ]

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(willResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(didBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(interruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(routeChanged(_:)), name: AVAudioSession.routeChangeNotification, object: nil)

        // Primero el bloqueador, después la página: así ni el primer anuncio llega a cargarse.
        AdBlock.install(into: content) { [weak self] ok in
            guard let self else { return }
            self.blockerActive = ok
            Log.add(ok ? "Bloqueo de anuncios activo" : "Bloqueo de red no disponible (sigue el de la página)")
            self.start()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.start() }
    }

    private func start() {
        guard !started else { return }
        started = true
        webView.load(URLRequest(url: Self.home))
    }

    // MARK: - Navegación

    func goHome() { webView.load(URLRequest(url: Self.home)) }
    func goBack() { if webView.canGoBack { webView.goBack() } }
    func reload() { webView.reload() }

    func search(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let url = Self.searchURL(query) else { return }
        webView.load(URLRequest(url: url))
    }

    static func searchURL(_ query: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "https://m.youtube.com/results?search_query=" + encoded)
    }

    /// Borra cookies y caché de YouTube (si algo se queda atascado). La sesión de Google se cierra.
    func resetData(completion: (() -> Void)? = nil) {
        let store = WKWebsiteDataStore.default()
        store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: records) { [weak self] in
                Log.add("Datos de YouTube borrados (\(records.count))")
                self?.goHome()
                completion?()
            }
        }
    }

    // MARK: - Reproducción

    func play() {
        userPaused = false
        takeOver()
        run("window.__prisma && __prisma.play()")
    }

    func pause() {
        userPaused = true
        run("window.__prisma && __prisma.pause()")
    }

    func toggle() { isPlaying ? pause() : play() }
    func next() { run("window.__prisma && __prisma.next()") }

    /// Va a sonar la música guardada: YouTube se calla.
    func pauseForOtherAudio() {
        guard isPlaying || !userPaused else { return }
        pause()
    }

    private func takeOver() {
        Activity.shared.source = .youtube
        if LocalPlayer.shared.isPlaying { LocalPlayer.shared.pause() }
        LocalPlayer.shared.releaseNowPlaying()
    }

    private func run(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    fileprivate func received(_ body: Any) {
        guard let message = body as? [String: Any], let event = message["ev"] as? String else { return }
        switch event {
        case "userPlay":
            userPaused = false
            takeOver()
        case "userPause", "remotePause":
            userPaused = true
        case "state":
            let playing = message["playing"] as? Bool ?? false
            let newTitle = message["title"] as? String ?? ""
            if playing != isPlaying { isPlaying = playing }
            if playing, !newTitle.isEmpty, newTitle != title {
                title = newTitle
                Log.add("YouTube: \(newTitle)")
            }
        case "ad":
            adsSkipped += 1
            Log.add("Anuncio saltado")
        default:
            break
        }
    }

    // MARK: - Pantalla bloqueada y segundo plano

    @objc private func willResignActive() {
        playingWhenLeaving = isPlaying && !userPaused
        run("window.__prismaBG = Date.now()")
    }

    /// iOS pausa los vídeos web al bloquear o salir de la app: se reanuda enseguida (solo el audio sigue).
    @objc private func didEnterBackground() {
        guard playingWhenLeaving else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        if backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "prisma.resume") { [weak self] in
                self?.endBackgroundTask()
            }
        }
        for delay in [0.3, 1.0, 2.0, 3.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, !self.userPaused else { return }
                self.run("window.__prismaBG = Date.now(); window.__prisma && __prisma.resume()")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.endBackgroundTask() }
    }

    @objc private func didBecomeActive() {
        run("window.__prismaBG = 0")
        if playingWhenLeaving, !userPaused, !isPlaying {
            run("window.__prisma && __prisma.resume()")
        }
        playingWhenLeaving = false
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// Llamadas, Siri, alarmas u otra app que se pone a sonar.
    @objc private func interruption(_ note: Notification) {
        guard let info = note.userInfo, let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
        DispatchQueue.main.async {
            if type == .began {
                self.resumeAfterInterruption = self.isPlaying && Activity.shared.source == .youtube
                self.run("window.__prismaHold = true")
            } else {
                self.run("window.__prismaHold = false")
                if options.contains(.shouldResume), self.resumeAfterInterruption, !self.userPaused {
                    try? AVAudioSession.sharedInstance().setActive(true)
                    self.run("window.__prisma && __prisma.resume()")
                }
                self.resumeAfterInterruption = false
            }
        }
    }

    /// Se desconectan los auriculares: pausa (y no se reanuda por el altavoz).
    @objc private func routeChanged(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
        DispatchQueue.main.async {
            guard self.isPlaying || !self.userPaused else { return }
            self.pause()
        }
    }
}

extension YouTubeBrowser: WKNavigationDelegate, WKUIDelegate {
    /// Enlaces que piden ventana nueva: se abren en la misma.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil, let url = action.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Log.add("La página de YouTube se cerró; recargando")
        isPlaying = false
        webView.reload()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        logFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        logFailure(error)
    }

    private func logFailure(_ error: Error) {
        let code = (error as NSError).code
        guard code != NSURLErrorCancelled, code != 102 else { return }   // 102: navegación sustituida
        Log.add("No se pudo cargar YouTube: \(error.localizedDescription)")
    }
}

/// Evita que la página retenga al navegador (WKUserContentController retiene a su receptor).
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: YouTubeBrowser?
    init(_ target: YouTubeBrowser) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.received(message.body)
    }
}
