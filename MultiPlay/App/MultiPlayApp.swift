import SwiftUI

@main
struct MultiPlayApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(AppState.shared)
                .environmentObject(AudioRouter.shared)
                .environmentObject(LibraryStore.shared)
                .environmentObject(LocalPlayer.shared)
                .environmentObject(YouTubeController.shared)
                .environmentObject(SpotifyController.shared)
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
        // Crea el WebView de YouTube desde el arranque para que CarPlay pueda
        // controlarlo aunque el usuario no haya abierto la pestaña.
        _ = YouTubeController.shared
        return true
    }
}
