import AVFoundation
import UIKit
import WebKit

struct YouTubeFavorite: Codable, Identifiable, Hashable {
    var id: String { url }
    let title: String
    let url: String
}

/// Navegador interno para YouTube / YouTube Music con bloqueo de anuncios.
/// Mantiene un único WKWebView para que siga sonando al cambiar de pestaña
/// y pueda controlarse desde CarPlay y la pantalla de bloqueo.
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

    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var artwork: UIImage?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var adShowing = false
    @Published private(set) var canGoBack = false
    @Published private(set) var isLoading = false
    @Published private(set) var loadError: String?
    @Published private(set) var blockerActive = false
    @Published private(set) var blockerEnabled: Bool
    @Published private(set) var aggressiveMode: Bool
    @Published private(set) var favorites: [YouTubeFavorite] = []
    /// Anuncios eliminados o saltados en esta sesión.
    @Published private(set) var adsBlocked = 0

    private var artworkURL: String?
    private var lastPublish = Date.distantPast
    private var pendingAutoplay = false
    private var observations: [NSKeyValueObservation] = []
    private var lastPageBlocked = 0
    private var wasPlayingBeforeBackground = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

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
        super.init()

        ucc.add(WeakScriptHandler(self), name: "mp")
        webView.navigationDelegate = self
        observations = [
            webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { self?.canGoBack = wv.canGoBack }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { self?.isLoading = wv.isLoading }
            }
        ]
        loadFavorites()
        installScripts()

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(appWillResignActive),
                       name: UIApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(appDidEnterBackground),
                       name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(appDidBecomeActive),
                       name: UIApplication.didBecomeActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(routeChanged(_:)),
                       name: AVAudioSession.routeChangeNotification, object: nil)

        // Compila el bloqueador antes de cargar la primera página.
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
                self.load(.youtube)
            }
        }
    }

    // MARK: - Ajustes del bloqueador

    func setBlocker(_ on: Bool) {
        blockerEnabled = on
        UserDefaults.standard.set(on, forKey: "ytBlocker")
        applyRuleList()
        installScripts()
        webView.reload()
    }

    func setAggressive(_ on: Bool) {
        aggressiveMode = on
        UserDefaults.standard.set(on, forKey: "ytAggressive2")
        installScripts()
        webView.reload()
    }

    private func applyRuleList() {
        contentController.removeAllContentRuleLists()
        if blockerEnabled, let ruleList { contentController.add(ruleList) }
        blockerActive = blockerEnabled && ruleList != nil
    }

    private func installScripts() {
        contentController.removeAllUserScripts()
        contentController.addUserScript(WKUserScript(source: YouTubeScripts.flag(blocking: blockerEnabled),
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

    // MARK: - Navegación

    func load(_ home: Home) { load(urlString: home.rawValue) }

    func load(urlString: String, autoplay: Bool = false) {
        guard let url = URL(string: urlString) else { return }
        pendingAutoplay = autoplay
        if autoplay { AudioRouter.shared.activate(.youtube) }
        loadError = nil
        webView.load(URLRequest(url: url))
    }

    func goBack() { webView.goBack() }

    func reload() {
        loadError = nil
        if webView.url == nil { load(.youtube) } else { webView.reload() }
    }

    // MARK: - Controles

    func play() {
        AudioRouter.shared.activate(.youtube)
        js("var v=document.querySelector('video'); if(v){v.play();}")
    }

    func pause() {
        wasPlayingBeforeBackground = false
        js("window.__mpUserPause = Date.now(); var v=document.querySelector('video'); if(v){v.pause();}")
    }
    func togglePlayPause() { isPlaying ? pause() : play() }
    func next() { js("window.__mpAction && window.__mpAction('nexttrack')") }
    func previous() { js("window.__mpAction && window.__mpAction('previoustrack')") }
    func seek(to s: Double) { js("var v=document.querySelector('video'); if(v){v.currentTime=\(s);}") }

    private func js(_ source: String) {
        webView.evaluateJavaScript(source, completionHandler: nil)
    }

    // MARK: - Favoritos

    func addCurrentToFavorites() {
        guard let url = webView.url?.absoluteString else { return }
        let name = title.isEmpty ? (webView.title ?? url) : title
        guard !favorites.contains(where: { $0.url == url }) else { return }
        favorites.insert(YouTubeFavorite(title: name, url: url), at: 0)
        saveFavorites()
    }

    func removeFavorites(at offsets: IndexSet) {
        favorites.remove(atOffsets: offsets)
        saveFavorites()
    }

    private func loadFavorites() {
        guard let data = UserDefaults.standard.data(forKey: "ytFavorites"),
              let list = try? JSONDecoder().decode([YouTubeFavorite].self, from: data) else { return }
        favorites = list
    }

    private func saveFavorites() {
        UserDefaults.standard.set(try? JSONEncoder().encode(favorites), forKey: "ytFavorites")
    }

    // MARK: - Estado / Now Playing

    fileprivate func receive(_ body: [String: Any]) {
        let playing = !(body["paused"] as? Bool ?? true)
        let newTitle = body["title"] as? String ?? ""
        let changed = playing != isPlaying || newTitle != title

        adShowing = body["ad"] as? Bool ?? false
        title = newTitle
        artist = body["artist"] as? String ?? ""
        currentTime = body["currentTime"] as? Double ?? 0
        duration = body["duration"] as? Double ?? 0

        if playing && !isPlaying { AudioRouter.shared.activate(.youtube) }
        isPlaying = playing

        // Contador de anuncios: el valor de la página se reinicia al cargar otra página.
        let pageBlocked = body["blocked"] as? Int ?? 0
        if pageBlocked < lastPageBlocked { lastPageBlocked = 0 }
        if pageBlocked > lastPageBlocked {
            adsBlocked += pageBlocked - lastPageBlocked
            lastPageBlocked = pageBlocked
        }

        if let art = body["artwork"] as? String, !art.isEmpty, art != artworkURL {
            artworkURL = art
            fetchArtwork(art)
        }
        if changed || Date().timeIntervalSince(lastPublish) > 5 { publishNowPlaying() }
    }

    private func publishNowPlaying() {
        guard AudioRouter.shared.active == .youtube, !adShowing, !title.isEmpty else { return }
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
                self.publishNowPlaying()
            }
        }.resume()
    }

    // MARK: - Segundo plano / pantalla bloqueada

    @objc private func appWillResignActive() {
        wasPlayingBeforeBackground = isPlaying && AudioRouter.shared.active == .youtube
        js("window.__mpBackground = true;")
    }

    @objc private func appDidBecomeActive() {
        js("window.__mpBackground = false;")
    }

    /// iOS pausa los vídeos web al bloquear la pantalla: se reanudan varias veces
    /// durante los primeros segundos, con tiempo extra de ejecución en segundo plano.
    @objc private func appDidEnterBackground() {
        guard wasPlayingBeforeBackground else { return }
        endBackgroundTask()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "YouTubeResume") { [weak self] in
            self?.endBackgroundTask()
        }
        for delay in [0.3, 0.9, 1.8, 3.0, 4.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.wasPlayingBeforeBackground, AudioRouter.shared.active == .youtube else { return }
                try? AVAudioSession.sharedInstance().setActive(true)
                self.js(YouTubeScripts.resumeIfPaused)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.endBackgroundTask() }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// Si se desconectan los auriculares o el coche, se pausa (no debe seguir por el altavoz).
    @objc private func routeChanged(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
        DispatchQueue.main.async {
            if AudioRouter.shared.active == .youtube { self.pause() }
        }
    }

    fileprivate func handleNavigationError(_ error: Error) {
        let ns = error as NSError
        // Cancelaciones normales, enlaces a la app de YouTube / App Store, etc.
        if ns.domain == NSURLErrorDomain && [NSURLErrorCancelled, NSURLErrorUnsupportedURL].contains(ns.code) { return }
        if ns.domain == "WebKitErrorDomain" && [101, 102, 204].contains(ns.code) { return }
        loadError = ns.localizedDescription
    }
}

extension YouTubeController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadError = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadError = nil
        guard pendingAutoplay else { return }
        pendingAutoplay = false
        // Da tiempo al reproductor de YouTube a inicializarse.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.play() }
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
