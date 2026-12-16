import UIKit
import WebKit

/// Mantiene el WKWebView de YouTube siempre dentro de la ventana (detrás de la interfaz)
/// cuando su pestaña no está visible. Si WebKit lo ve fuera de la ventana, puede
/// pausar o frenar la reproducción.
enum WebViewParking {
    static func keyWindow() -> UIWindow? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        return windows.first(where: { $0.isKeyWindow }) ?? windows.first
    }

    static func park(_ webView: WKWebView) {
        guard let window = keyWindow(), webView.superview !== window else { return }
        webView.removeFromSuperview()
        webView.isUserInteractionEnabled = false
        webView.frame = window.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.insertSubview(webView, at: 0)   // detrás de toda la interfaz
    }

    static func parkIfNeeded(_ webView: WKWebView) {
        if webView.window == nil { park(webView) }
    }
}

/// Contenedor de la pestaña YouTube: muestra el WebView y lo "aparca" al salir.
final class WebViewContainer: UIView {
    let webView: WKWebView

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            webView.removeFromSuperview()
            webView.isUserInteractionEnabled = true
            webView.frame = bounds
            webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(webView)
        } else if webView.superview === self {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window == nil, self.webView.superview === self else { return }
                WebViewParking.park(self.webView)
            }
        }
    }
}
