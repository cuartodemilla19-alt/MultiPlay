import SwiftUI
import UIKit

/// Navegación compartida entre pestañas y avisos breves.
final class AppState: ObservableObject {
    static let shared = AppState()

    enum Tab: Hashable { case home, search, library, youtube }

    @Published var tab: Tab = .home
    /// Búsqueda pedida desde otra pantalla (p. ej. un género en Inicio).
    @Published var pendingSearch: String?
    @Published var showNowPlaying = false
    /// Aviso breve en la parte inferior ("Añadida a la playlist…").
    @Published private(set) var toastText: String?

    private var toastWork: DispatchWorkItem?

    private init() {}

    func search(_ query: String) {
        pendingSearch = query
        tab = .search
        showNowPlaying = false
    }

    func toast(_ text: String) {
        toastWork?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { toastText = text }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.25)) { self?.toastText = nil }
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }
}

/// Rutas de navegación de Inicio y Biblioteca.
enum LibraryRoute: Hashable {
    case group(MediaGroup)
    case allSongs
    case imported
    case liked
    case recent
    case playlist(UUID)
    case hidden
    case stats
    case radio
    case spotify
    case youtube
}

/// Diálogos de texto con UIKit: funcionan encima de cualquier hoja o pantalla completa.
enum Prompt {
    static func text(title: String,
                     message: String? = nil,
                     placeholder: String,
                     initial: String = "",
                     action: String,
                     completion: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = placeholder
            field.text = initial
            field.autocapitalizationType = .sentences
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Cancelar", style: .cancel))
        alert.addAction(UIAlertAction(title: action, style: .default) { [weak alert] _ in
            completion(alert?.textFields?.first?.text ?? "")
        })
        present(alert)
    }

    static func confirm(title: String, message: String?, action: String, completion: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancelar", style: .cancel))
        alert.addAction(UIAlertAction(title: action, style: .destructive) { _ in completion() })
        present(alert)
    }

    static func share(_ url: URL) {
        present(UIActivityViewController(activityItems: [url], applicationActivities: nil))
    }

    private static func present(_ controller: UIViewController) {
        guard var top = WebViewParking.keyWindow()?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        }
        top.present(controller, animated: true)
    }

    /// Crea una playlist nueva (opcionalmente con canciones).
    static func newPlaylist(with items: [MediaItem] = [], completion: ((Playlist) -> Void)? = nil) {
        text(title: "Nueva playlist", placeholder: "Nombre de la playlist", action: "Crear") { name in
            let list = UserLibrary.shared.createPlaylist(named: name, with: items)
            AppState.shared.toast(items.isEmpty ? "Playlist «\(list.name)» creada" : "Añadida a «\(list.name)»")
            completion?(list)
        }
    }
}

/// Aspecto de las barras del sistema: cristal oscuro, bordes finos y acento cian.
enum Appearance {
    static let accent = UIColor(red: 0.36, green: 0.92, blue: 1.0, alpha: 1)

    static func configure() {
        let blur = UIBlurEffect(style: .systemUltraThinMaterialDark)
        let hairline = UIColor(white: 1, alpha: 0.08)

        let tab = UITabBarAppearance()
        tab.configureWithDefaultBackground()
        tab.backgroundEffect = blur
        tab.backgroundColor = UIColor(red: 0.02, green: 0.025, blue: 0.035, alpha: 0.72)
        tab.shadowColor = hairline
        let item = UITabBarItemAppearance()
        let dim = UIColor(white: 1, alpha: 0.42)
        let font = UIFont.systemFont(ofSize: 10, weight: .medium)
        item.normal.iconColor = dim
        item.normal.titleTextAttributes = [.foregroundColor: dim, .font: font]
        item.selected.iconColor = accent
        item.selected.titleTextAttributes = [.foregroundColor: accent, .font: font]
        tab.stackedLayoutAppearance = item
        tab.inlineLayoutAppearance = item
        tab.compactInlineLayoutAppearance = item
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let nav = UINavigationBarAppearance()
        nav.configureWithDefaultBackground()
        nav.backgroundEffect = blur
        nav.backgroundColor = UIColor(red: 0.027, green: 0.031, blue: 0.045, alpha: 0.6)
        nav.shadowColor = hairline
        nav.titleTextAttributes = [.foregroundColor: UIColor.white,
                                   .font: UIFont.systemFont(ofSize: 16, weight: .semibold)]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white,
                                        .font: UIFont.systemFont(ofSize: 30, weight: .semibold)]
        let edge = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        edge.titleTextAttributes = nav.titleTextAttributes
        edge.largeTitleTextAttributes = nav.largeTitleTextAttributes
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = edge
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().tintColor = .white

        UISlider.appearance().minimumTrackTintColor = accent
        UISwitch.appearance().onTintColor = accent
    }
}
