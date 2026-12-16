import SwiftUI
import UIKit

/// Navegación compartida entre pestañas.
final class AppState: ObservableObject {
    static let shared = AppState()

    enum Tab: Hashable { case home, search, library, youtube }

    @Published var tab: Tab = .home
    /// Búsqueda pedida desde otra pantalla (p. ej. un género en Inicio).
    @Published var pendingSearch: String?
    @Published var showNowPlaying = false

    private init() {}

    func search(_ query: String) {
        pendingSearch = query
        tab = .search
    }
}

/// Rutas de navegación de Inicio y Biblioteca.
enum LibraryRoute: Hashable {
    case group(MediaGroup)
    case allSongs
    case imported
    case liked
    case recent
    case spotify
}

/// Aspecto de las barras del sistema (oscuro, estilo reproductor profesional).
enum Appearance {
    static func configure() {
        let background = UIColor(red: 0.071, green: 0.071, blue: 0.071, alpha: 1)

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(white: 0.035, alpha: 1)
        tab.shadowColor = .clear
        let item = UITabBarItemAppearance()
        let dim = UIColor(white: 0.62, alpha: 1)
        item.normal.iconColor = dim
        item.normal.titleTextAttributes = [.foregroundColor: dim]
        item.selected.iconColor = .white
        item.selected.titleTextAttributes = [.foregroundColor: UIColor.white]
        tab.stackedLayoutAppearance = item
        tab.inlineLayoutAppearance = item
        tab.compactInlineLayoutAppearance = item
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = background
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: UIColor.white,
                                   .font: UIFont.systemFont(ofSize: 17, weight: .bold)]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white,
                                        .font: UIFont.systemFont(ofSize: 32, weight: .heavy)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().tintColor = .white
    }
}
