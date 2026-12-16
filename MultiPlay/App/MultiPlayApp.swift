import SwiftUI

@main
struct MultiPlayApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .appEnvironment()
                .onOpenURL { url in
                    _ = SpotifyController.shared.handle(url: url)
                }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Appearance.configure()
        AudioRouter.shared.configure()
        LibraryStore.shared.reload()
        _ = AudioEffects.shared      // carga el ecualizador antes de la primera canción
        _ = UserLibrary.shared
        _ = Player.shared            // recupera la última sesión (en pausa)
        // El WebView de YouTube se crea desde el arranque para que CarPlay pueda
        // usarlo aunque no se abra la pestaña.
        _ = YouTubeController.shared
        #if DEBUG
        UITestHooks.runScenarioIfNeeded()
        #endif
        return true
    }
}
