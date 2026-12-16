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

    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var artwork: UIImage?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var adShowing = false
    @Published private(set) var canGoBack = false
    @Published private(set) var blockerActive = false
    @Published private(set) var favorites: [YouTubeFavorite] = []

    private var artworkURL: String?
    private var lastPublish = Date.distantPast
    private var pendingAutoplay = false
    private var backObservation: NSKeyValueObservation?

    private override init() {
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: YouTubeScripts.documentStart, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.addUserScript(WKUserScript(source: YouTubeScripts.documentEnd, injectionTime: .atDocumentEnd, forMainFrameOnly: true))

        let config = WKWebViewConfiguration()
        config.userContentController = ucc
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        contentController = ucc
        webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        super.init()

        ucc.add(WeakScriptHandler(self), name: "mp")
        webView.navigationDelegate = self
        backObservation = webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
            DispatchQueue.main.async { self?.canGoBack = wv.canGoBack }
        }
        loadFavorites()

        // Compila el bloqueador antes de cargar la primera página.
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: AdBlockRules.identifier,
                                                                encodedContentRuleList: AdBlockRules.json) { [weak self] list, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let list {
                    self.contentController.add(list)
                    self.blockerActive = true
                } else {
                    print("Error compilando el bloqueador:", error ?? "desconocido")
                }
                self.load(.youtube)
            }
        }
    }

    // MARK: - Navegación

    func load(_ home: Home) { load(urlString: home.rawValue) }

    func load(urlString: String, autoplay: Bool = false) {
        guard let url = URL(string: urlString) else { return }
        pendingAutoplay = autoplay
        if autoplay { AudioRouter.shared.activate(.youtube) }
        webView.load(URLRequest(url: url))
    }

    func goBack() { webView.goBack() }
    func reload() { webView.reload() }

    // MARK: - Controles

    func play() {
        AudioRouter.shared.activate(.youtube)
        js("var v=document.querySelector('video'); if(v){v.play();}")
    }

    func pause() { js("var v=document.querySelector('video'); if(v){v.pause();}") }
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
}

extension YouTubeController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard pendingAutoplay else { return }
        pendingAutoplay = false
        // Da tiempo al reproductor de YouTube a inicializarse.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.play() }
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
