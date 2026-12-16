import UIKit
import WebKit

/// Mantiene los WKWebView de los reproductores web siempre dentro de la ventana
/// (detrás de la interfaz) cuando no se están mostrando. Si WebKit los ve fuera
/// de la ventana, puede pausar o frenar la reproducción.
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

/// Muestra un WebView compartido (pestaña YouTube o vídeo en "Ahora suena").
/// Si hay varios contenedores a la vez, se lo queda el último que apareció;
/// al desaparecer, vuelve al anterior o se aparca detrás de la interfaz.
final class WebViewContainer: UIView {
    let webView: WKWebView
    let interactive: Bool

    private struct Weak { weak var view: WebViewContainer? }
    private static var stack: [Weak] = []

    init(webView: WKWebView, interactive: Bool = true) {
        self.webView = webView
        self.interactive = interactive
        super.init(frame: .zero)
        clipsToBounds = true
        backgroundColor = .black
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        Self.stack.removeAll { $0.view == nil || $0.view === self }
        if window != nil {
            Self.stack.append(Weak(view: self))
            attach()
        } else if webView.superview === self {
            DispatchQueue.main.async { [weak self] in self?.handOver() }
        }
    }

    private func attach() {
        webView.removeFromSuperview()
        webView.isUserInteractionEnabled = interactive
        webView.frame = bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(webView)
    }

    /// Devuelve el WebView al contenedor anterior que siga visible, o lo aparca.
    private func handOver() {
        guard window == nil, webView.superview === self else { return }
        if let previous = Self.stack.last(where: { $0.view?.webView === webView && $0.view?.window != nil })?.view {
            previous.attach()
        } else {
            WebViewParking.park(webView)
        }
    }
}
