import SwiftUI
import UIKit

/// La app va en vertical; Cover Flow y el casete también se pueden ver con el móvil de costado.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }
}

enum OrientationLock {
    private(set) static var mask: UIInterfaceOrientationMask = .portrait
    /// Pantallas abiertas que dejan girar (Cover Flow puede abrir el casete encima).
    private static var holders = 0

    static func allowLandscape(_ allow: Bool) {
        holders = max(holders + (allow ? 1 : -1), 0)
        let wanted: UIInterfaceOrientationMask = holders > 0 ? .allButUpsideDown : .portrait
        guard wanted != mask else { return }
        mask = wanted
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
        where scene.session.role == .windowApplication {
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            // Al salir, vuelve a ponerse en vertical aunque el móvil siga de costado.
            if wanted == .portrait {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
            }
        }
    }
}

private struct AllowsLandscape: ViewModifier {
    @State private var holding = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !holding else { return }
                holding = true
                OrientationLock.allowLandscape(true)
            }
            .onDisappear {
                guard holding else { return }
                holding = false
                OrientationLock.allowLandscape(false)
            }
    }
}

extension View {
    /// Esta pantalla se puede girar (horizontal a pantalla completa).
    func allowsLandscape() -> some View { modifier(AllowsLandscape()) }
}
