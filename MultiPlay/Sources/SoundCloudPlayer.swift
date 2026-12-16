import AVFoundation
import UIKit
import WebKit

/// Reproduce canciones de SoundCloud con su reproductor oficial para webs (Widget API),
/// en un WKWebView oculto.
final class SoundCloudPlayer: NSObject {
    static let shared = SoundCloudPlayer()

    let webView: WKWebView
    private(set) var loadedID: String?
    private var wantsPlay = false
    private var started = false
    private var playing = false
    var isAudible: Bool { playing }
    private var duration: Double = 0
    private var wasPlayingBeforeBackground = false

    /// Mantiene la página "visible" para que el audio no se pare al bloquear la pantalla.
    private static let visibility = """
    (function(){try{Object.defineProperty(document,'hidden',{get:function(){return false;},configurable:true});\
    Object.defineProperty(document,'visibilityState',{get:function(){return 'visible';},configurable:true});}catch(e){}\
    ['visibilitychange','webkitvisibilitychange'].forEach(function(ev){document.addEventListener(ev,function(e){e.stopImmediatePropagation();},true);});})();
    """

    private override init() {
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: Self.visibility, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let config = WKWebViewConfiguration()
        config.userContentController = ucc
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.applicationNameForUserAgent = "Version/18.5 Mobile/15E148 Safari/604.1"
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 200), configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        super.init()
        ucc.add(SCMessageHandler(self), name: "sc")

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(willResignActive),
                       name: UIApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(didEnterBackground),
                       name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    func load(_ item: MediaItem, autoplay: Bool, startAt: Double) {
        loadedID = item.id
        wantsPlay = autoplay
        started = false
        playing = false
        duration = item.duration
        WebViewParking.parkIfNeeded(webView)
        webView.loadHTMLString(Self.page(trackURL: item.ref, autoplay: autoplay, start: startAt),
                               baseURL: URL(string: "https://w.soundcloud.com/"))
        guard autoplay else { return }
        let id = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 18) { [weak self] in
            guard let self, self.loadedID == id, self.wantsPlay, !self.started else { return }
            Player.shared.backendFailed(.soundcloud, id: id,
                                        message: "SoundCloud no respondió. Comprueba la conexión o que la canción sea pública.")
        }
    }

    func play() {
        wantsPlay = true
        js("window.mp && window.mp.play();")
    }

    func pause() {
        wantsPlay = false
        js("window.mp && window.mp.pause();")
    }

    func seek(to seconds: Double) {
        js("window.mp && window.mp.seek(\(max(0, seconds)));")
    }

    func stop() {
        guard loadedID != nil else { return }
        wantsPlay = false
        loadedID = nil
        js("window.mp && window.mp.pause();")
        webView.loadHTMLString("<html></html>", baseURL: nil)
    }

    private func js(_ s: String) { webView.evaluateJavaScript(s, completionHandler: nil) }

    fileprivate func receive(_ body: [String: Any]) {
        guard let id = loadedID, let event = body["ev"] as? String else { return }
        switch event {
        case "play":
            started = true
            playing = true
            Player.shared.backendState(.soundcloud, id: id, playing: true, buffering: false)
        case "pause":
            playing = false
            Player.shared.backendState(.soundcloud, id: id, playing: false, buffering: false)
        case "duration":
            if let d = body["d"] as? Double, d > 0 { duration = d }
        case "progress":
            let t = body["t"] as? Double ?? 0
            Player.shared.backendTime(.soundcloud, id: id, elapsed: t, duration: duration)
        case "finish":
            playing = false
            Player.shared.backendFinished(.soundcloud, id: id)
        case "error":
            Player.shared.backendFailed(.soundcloud, id: id,
                                        message: "SoundCloud no permite reproducir esta canción fuera de su app.")
        default:
            break
        }
    }

    @objc private func willResignActive() {
        wasPlayingBeforeBackground = playing && loadedID != nil
    }

    @objc private func didEnterBackground() {
        guard wasPlayingBeforeBackground else { return }
        for delay in [0.4, 1.2, 2.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.wasPlayingBeforeBackground, self.wantsPlay, !self.playing else { return }
                try? AVAudioSession.sharedInstance().setActive(true)
                self.js("window.mp && window.mp.play();")
            }
        }
    }

    private static func page(trackURL: String, autoplay: Bool, start: Double) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = trackURL.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        let src = "https://w.soundcloud.com/player/?url=\(encoded)&auto_play=\(autoplay)&visual=false&show_artwork=false&buying=false&sharing=false&download=false&show_comments=false"
        return """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <script src="https://w.soundcloud.com/player/api.js"></script></head>
        <body style="margin:0;background:transparent">
        <iframe id="sc" width="100%" height="166" scrolling="no" frameborder="no" allow="autoplay" src="\(src)"></iframe>
        <script>
        (function(){
          function post(m){ try { window.webkit.messageHandlers.sc.postMessage(m); } catch (e) {} }
          var w = SC.Widget(document.getElementById('sc'));
          var start = \(Int(start)), auto = \(autoplay);
          window.mp = {
            play: function(){ w.play(); },
            pause: function(){ w.pause(); },
            seek: function(s){ w.seekTo(s * 1000); }
          };
          var E = SC.Widget.Events;
          w.bind(E.READY, function(){
            w.getDuration(function(d){ post({ ev: 'duration', d: d / 1000 }); });
            if (start > 0) w.seekTo(start * 1000);
            if (auto) w.play();
          });
          w.bind(E.PLAY, function(){ post({ ev: 'play' }); });
          w.bind(E.PAUSE, function(){ post({ ev: 'pause' }); });
          w.bind(E.FINISH, function(){ post({ ev: 'finish' }); });
          w.bind(E.ERROR, function(){ post({ ev: 'error' }); });
          w.bind(E.PLAY_PROGRESS, function(e){ post({ ev: 'progress', t: (e.currentPosition || 0) / 1000 }); });
        })();
        </script></body></html>
        """
    }
}

private final class SCMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: SoundCloudPlayer?
    init(_ target: SoundCloudPlayer) { self.target = target }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        target?.receive(body)
    }
}
