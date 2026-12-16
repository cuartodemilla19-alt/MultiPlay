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
/// Dos formas de uso:
/// - **Cola nativa**: buscas y eliges canciones en la interfaz de la app; el WebView,
///   oculto, solo hace de reproductor (`loadVideoById`, sin recargar la página).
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

    // MARK: Estado de reproducción
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var artwork: UIImage?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var adShowing = false
    /// Esperando a que YouTube empiece a sonar.
    @Published private(set) var isBuffering = false
    /// Explicación si YouTube no consigue reproducir la canción.
    @Published private(set) var playbackError: String?

    // MARK: Cola nativa y colecciones
    @Published private(set) var current: YouTubeSong?
    @Published private(set) var queue: [YouTubeSong] = []
    @Published private(set) var queueIndex = 0
    @Published private(set) var queueTitle = ""
    @Published private(set) var liked: [YouTubeSong] = []
    @Published private(set) var recent: [YouTubeSong] = []

    // MARK: Navegador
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
    private var autoplayUntil = Date.distantPast
    private var observations: [NSKeyValueObservation] = []
    private var lastPageBlocked = 0
    private var wasPlayingBeforeBackground = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var requestedAt = Date.distantPast
    private var pageVideoID = ""
    private var endedHandledFor: String?
    private var consecutiveErrors = 0

    private static let playScript = """
    (function(){var p=document.getElementById('movie_player');if(p&&p.playVideo){p.playVideo();}\
    var v=document.querySelector('video');if(v&&v.paused){var r=v.play();if(r&&r.catch){r.catch(function(){});}}})()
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
        super.init()

        liked = Self.loadSongs("ytLiked")
        recent = Self.loadSongs("ytRecent")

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
                if self.webView.url == nil { self.load(.youtube) }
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

    // MARK: - Cola nativa

    /// Reproduce una lista de canciones empezando por `index`.
    func play(_ songs: [YouTubeSong], startAt index: Int, from source: String) {
        guard songs.indices.contains(index) else { return }
        queue = songs
        queueIndex = index
        queueTitle = source
        consecutiveErrors = 0
        start(songs[index])
    }

    /// Añade una canción justo después de la actual.
    func playNext(_ song: YouTubeSong) {
        guard current != nil, !queue.isEmpty else {
            play([song], startAt: 0, from: "YouTube")
            return
        }
        queue.insert(song, at: min(queueIndex + 1, queue.count))
    }

    func jump(to index: Int) {
        guard queue.indices.contains(index) else { return }
        queueIndex = index
        start(queue[index])
    }

    private func start(_ song: YouTubeSong) {
        current = song
        title = song.title
        artist = song.artist
        duration = song.duration
        currentTime = 0
        isPlaying = false
        adShowing = false
        isBuffering = true
        playbackError = nil
        endedHandledFor = nil
        requestedAt = Date()
        if artworkURL != song.thumbnail {
            artwork = nil
            artworkURL = song.thumbnail
            fetchArtwork(song.thumbnail)
        }
        addRecent(song)
        AudioRouter.shared.activate(.youtube)
        publishNowPlaying()
        keepAliveInBackground()

        // Si ya hay un reproductor cargado se cambia de canción sin recargar la página:
        // es más rápido y sigue funcionando con la pantalla bloqueada.
        let id = song.id
        let script = "(function(){var p=document.getElementById('movie_player');" +
            "if(p&&p.loadVideoById&&location.pathname==='/watch'){p.loadVideoById('\(id)');return 'ok';}return 'no';})()"
        webView.evaluateJavaScript(script) { [weak self] result, _ in
            guard let self, self.current?.id == id else { return }
            if (result as? String) != "ok" { self.loadWatchPage(id) }
        }
        watchdog(id)
    }

    private func loadWatchPage(_ id: String) {
        guard YouTubeSearch.isValidID(id), let url = URL(string: "https://m.youtube.com/watch?v=\(id)") else { return }
        autoplayUntil = Date().addingTimeInterval(25)
        loadError = nil
        webView.load(URLRequest(url: url))
    }

    /// Si YouTube no arranca, se insiste y, al final, se explica qué pasa.
    private func watchdog(_ id: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.current?.id == id, self.isBuffering, !self.isPlaying,
                  self.pageVideoID == id else { return }
            self.js(Self.playScript)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, self.current?.id == id, self.isBuffering, !self.isPlaying else { return }
            if self.pageVideoID == id { self.js(Self.playScript) } else { self.loadWatchPage(id) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 28) { [weak self] in
            guard let self, self.current?.id == id, self.isBuffering, !self.isPlaying else { return }
            self.isBuffering = false
            self.playbackError = "YouTube no empezó a reproducir. Prueba otra canción o abre la pestaña YouTube para ver qué ocurre."
        }
    }

    private func advance(auto: Bool) {
        guard current != nil, !queue.isEmpty else { return }
        let router = AudioRouter.shared
        if auto && router.repeatMode == .one {
            start(queue[min(queueIndex, queue.count - 1)])
            return
        }
        if router.shuffle && queue.count > 1 {
            var n = Int.random(in: 0..<queue.count)
            if n == queueIndex { n = (n + 1) % queue.count }
            queueIndex = n
        } else if queueIndex + 1 < queue.count {
            queueIndex += 1
        } else if router.repeatMode == .all {
            queueIndex = 0
        } else {
            return   // fin de la cola: YouTube continúa con su reproducción automática
        }
        start(queue[queueIndex])
    }

    var upNext: [YouTubeSong] {
        guard current != nil, queueIndex + 1 < queue.count else { return [] }
        return Array(queue[(queueIndex + 1)...])
    }

    // MARK: - Me gusta y recientes

    func isLiked(_ song: YouTubeSong) -> Bool { liked.contains { $0.id == song.id } }

    func toggleLike(_ song: YouTubeSong) {
        if let i = liked.firstIndex(where: { $0.id == song.id }) {
            liked.remove(at: i)
        } else {
            liked.insert(song, at: 0)
        }
        Self.saveSongs(liked, key: "ytLiked")
    }

    func removeRecent(_ song: YouTubeSong) {
        recent.removeAll { $0.id == song.id }
        Self.saveSongs(recent, key: "ytRecent")
    }

    private func addRecent(_ song: YouTubeSong) {
        recent.removeAll { $0.id == song.id }
        recent.insert(song, at: 0)
        if recent.count > 40 { recent.removeLast(recent.count - 40) }
        Self.saveSongs(recent, key: "ytRecent")
    }

    private static func saveSongs(_ list: [YouTubeSong], key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: key)
    }

    private static func loadSongs(_ key: String) -> [YouTubeSong] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([YouTubeSong].self, from: data) else { return [] }
        return list
    }

    // MARK: - Navegador

    func load(_ home: Home) { load(urlString: home.rawValue) }

    func load(urlString: String, autoplay: Bool = false) {
        guard let url = URL(string: urlString) else { return }
        leaveNativeMode()
        if autoplay {
            autoplayUntil = Date().addingTimeInterval(25)
            AudioRouter.shared.activate(.youtube)
        }
        loadError = nil
        webView.load(URLRequest(url: url))
    }

    func goBack() { webView.goBack() }

    func reload() {
        loadError = nil
        if webView.url == nil { load(.youtube) } else { webView.reload() }
    }

    private func leaveNativeMode() {
        current = nil
        queue = []
        queueIndex = 0
        queueTitle = ""
        isBuffering = false
        playbackError = nil
    }

    // MARK: - Controles

    func play() {
        // La página tiene otro vídeo (se recargó o se navegó): se vuelve a cargar la canción.
        if let song = current, !isBuffering, pageVideoID != song.id {
            start(song)
            return
        }
        AudioRouter.shared.activate(.youtube)
        playbackError = nil
        js(Self.playScript)
    }

    func pause() {
        wasPlayingBeforeBackground = false
        isBuffering = false
        js("window.__mpUserPause=Date.now();var p=document.getElementById('movie_player');if(p&&p.pauseVideo){p.pauseVideo();}" +
           "var v=document.querySelector('video');if(v){v.pause();}")
    }

    func togglePlayPause() { isPlaying ? pause() : play() }

    func next() {
        if current != nil && !queue.isEmpty {
            advance(auto: false)
        } else {
            js("window.__mpAction && window.__mpAction('nexttrack')")
        }
    }

    func previous() {
        if current != nil && !queue.isEmpty {
            if currentTime > 3 || queueIndex == 0 {
                seek(to: 0)
            } else {
                queueIndex -= 1
                start(queue[queueIndex])
            }
        } else {
            js("window.__mpAction && window.__mpAction('previoustrack')")
        }
    }

    func seek(to s: Double) {
        guard s.isFinite else { return }
        js("(function(){var p=document.getElementById('movie_player');if(p&&p.seekTo){p.seekTo(\(s),true);}" +
           "else{var v=document.querySelector('video');if(v){v.currentTime=\(s);}}})()")
        currentTime = s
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

    // MARK: - Estado que envía la página

    fileprivate func receive(_ body: [String: Any]) {
        let playing = !(body["paused"] as? Bool ?? true)
        let vid = body["vid"] as? String ?? ""
        let ended = body["ended"] as? Bool ?? false
        let pageError = (body["error"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let wasPlaying = isPlaying
        let oldTitle = title
        pageVideoID = vid
        adShowing = body["ad"] as? Bool ?? false

        // Contador de anuncios: el valor de la página se reinicia al cargar otra página.
        let pageBlocked = body["blocked"] as? Int ?? 0
        if pageBlocked < lastPageBlocked { lastPageBlocked = 0 }
        if pageBlocked > lastPageBlocked {
            adsBlocked += pageBlocked - lastPageBlocked
            lastPageBlocked = pageBlocked
        }

        // Si el usuario abre otro vídeo en el navegador, se abandona la cola nativa.
        if let song = current, !vid.isEmpty, vid != song.id, playing,
           Date().timeIntervalSince(requestedAt) > 8 {
            leaveNativeMode()
        }

        if let song = current {
            let onSong = vid == song.id
            isPlaying = playing && onSong
            if onSong {
                currentTime = body["currentTime"] as? Double ?? 0
                let d = body["duration"] as? Double ?? 0
                if d > 0 && !adShowing { duration = d }
                if playing && !adShowing {
                    isBuffering = false
                    playbackError = nil
                    consecutiveErrors = 0
                    autoplayUntil = .distantPast
                    endBackgroundTask()
                }
                if ended && !adShowing && endedHandledFor != song.id {
                    endedHandledFor = song.id
                    keepAliveInBackground()
                    advance(auto: true)
                    return
                }
            }
            if !pageError.isEmpty, onSong || isBuffering, playbackError == nil {
                isBuffering = false
                playbackError = "YouTube: \(pageError)"
                consecutiveErrors += 1
                // Canción no disponible: pasa a la siguiente (sin entrar en bucle si fallan todas).
                if consecutiveErrors < 3 && queueIndex + 1 < queue.count {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                        guard let self, self.current?.id == song.id else { return }
                        self.advance(auto: false)
                    }
                }
            }
        } else {
            // Modo navegador: los datos salen de la página.
            title = body["title"] as? String ?? ""
            artist = body["artist"] as? String ?? ""
            currentTime = body["currentTime"] as? Double ?? 0
            duration = body["duration"] as? Double ?? 0
            isPlaying = playing
            if let art = body["artwork"] as? String, !art.isEmpty, art != artworkURL {
                artworkURL = art
                fetchArtwork(art)
            }
        }

        if isPlaying {
            autoplayUntil = .distantPast
            if !wasPlaying { AudioRouter.shared.activate(.youtube) }
        }
        if isPlaying != wasPlaying || title != oldTitle || Date().timeIntervalSince(lastPublish) > 5 {
            publishNowPlaying()
        }
    }

    private func publishNowPlaying() {
        guard AudioRouter.shared.active == .youtube, !adShowing, !title.isEmpty else { return }
        lastPublish = Date()
        NowPlaying.publish(title: title, artist: artist, album: current?.album,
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
        keepAliveInBackground(force: true)
        for delay in [0.3, 0.9, 1.8, 3.0, 4.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.wasPlayingBeforeBackground, AudioRouter.shared.active == .youtube else { return }
                try? AVAudioSession.sharedInstance().setActive(true)
                self.js(YouTubeScripts.resumeIfPaused)
            }
        }
    }

    /// Pide a iOS unos segundos extra para cambiar de canción con la pantalla bloqueada.
    private func keepAliveInBackground(force: Bool = false) {
        guard force || UIApplication.shared.applicationState == .background else { return }
        endBackgroundTask()
        let task = UIApplication.shared.beginBackgroundTask(withName: "YouTubePlayback") { [weak self] in
            self?.endBackgroundTask()
        }
        backgroundTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in
            guard let self, self.backgroundTask == task else { return }
            self.endBackgroundTask()
        }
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
        if current != nil && isBuffering {
            isBuffering = false
            playbackError = "Sin conexión con YouTube: \(ns.localizedDescription)"
        }
    }

    fileprivate func pageFinishedLoading() {
        loadError = nil
        guard Date() < autoplayUntil else { return }
        // Da tiempo al reproductor de YouTube a inicializarse y lo arranca.
        for delay in [1.0, 2.5, 4.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, Date() < self.autoplayUntil, !self.isPlaying else { return }
                self.js(Self.playScript)
            }
        }
    }
}

extension YouTubeController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadError = nil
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
