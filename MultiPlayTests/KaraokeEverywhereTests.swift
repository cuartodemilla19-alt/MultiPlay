import XCTest
import SwiftUI
import UIKit
import Darwin
@testable import MultiPlay

/// SwiftUI solo publica sus botones a accesibilidad cuando hay algo que los lea (VoiceOver, pruebas
/// de interfaz). En una prueba normal se enciende el modo «automatización» del sistema, como hacen
/// las librerías de pruebas de accesibilidad. Solo en las pruebas; la app no lo usa.
enum AccessibilityForTests {
    static let enabled: Bool = {
        let root = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        for path in [root + "/usr/lib/libAccessibility.dylib", "/usr/lib/libAccessibility.dylib"] {
            guard let handle = dlopen(path, RTLD_NOW), let symbol = dlsym(handle, "_AXSSetAutomationEnabled") else { continue }
            typealias Setter = @convention(c) (Int32) -> Void
            unsafeBitCast(symbol, to: Setter.self)(1)
            return true
        }
        return false
    }()
}

/// El karaoke se abre desde todas las vistas del reproductor (moderna, casete, CD y minimalista),
/// de pie y de costado, cuando suena algo de Unlimited.
final class KaraokeEverywhereTests: XCTestCase {
    private let song = YouTubeSong(id: "kJQP7kiw5Fk", title: "Despacito", artist: "Luis Fonsi",
                                   album: "", duration: 280, thumbnail: "")

    override func setUp() {
        super.setUp()
        XCTAssertTrue(AccessibilityForTests.enabled, "No se pudo activar la accesibilidad para la prueba")
        YouTubePlayer.shared.play([song], startAt: 0, radio: false)
        YouTubePlayer.shared.pause()
    }

    private func views() -> [(String, AnyView)] {
        let player = YouTubePlayer.shared
        return [
            ("Moderno", AnyView(NowPlayingSheet(player: player))),
            ("Casete", AnyView(CassettePlayerView(player: player))),
            ("CD", AnyView(CDPlayerView(player: player))),
            ("Minimalista", AnyView(MinimalPlayerView(player: player)))
        ]
    }

    /// Recorre los elementos de accesibilidad (lo que lee VoiceOver) buscando un botón.
    private func element(labeled label: String, in root: NSObject) -> NSObject? {
        var seen = 0
        func walk(_ object: NSObject, depth: Int) -> NSObject? {
            guard depth < 60, seen < 5000 else { return nil }
            seen += 1
            if object.accessibilityLabel == label { return object }
            var children: [NSObject] = []
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                children = (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject }
            } else if let elements = object.accessibilityElements as? [NSObject] {
                children = elements
            }
            if let view = object as? UIView { children += view.subviews }
            for child in children { if let found = walk(child, depth: depth + 1) { return found } }
            return nil
        }
        return walk(root, depth: 0)
    }

    private func spin(_ seconds: Double) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testKaraokeOpensFromEveryPlayerView() throws {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var report: [String] = []
        for size in [CGSize(width: 393, height: 852), CGSize(width: 852, height: 393)] {
            let orientation = size.width > size.height ? "de costado" : "de pie"
            for (name, view) in views() {
                let host = UIHostingController(rootView: view)
                let window = UIWindow(frame: CGRect(origin: .zero, size: size))
                window.windowScene = scene
                window.rootViewController = host
                window.makeKeyAndVisible()
                spin(0.6)

                XCTAssertNotNil(element(labeled: "A continuación", in: host.view) ?? element(labeled: "Cerrar", in: host.view),
                                "\(name) \(orientation): no se ven los botones (la prueba no puede leer la pantalla)")
                let key = element(labeled: "Karaoke", in: host.view)
                XCTAssertNotNil(key, "\(name) \(orientation): falta el botón de karaoke")
                if let key {
                    _ = key.accessibilityActivate()
                    spin(1.0)
                    let opened = host.presentedViewController != nil
                    XCTAssertTrue(opened, "\(name) \(orientation): el botón no abre el karaoke")
                    report.append("\(name) \(orientation): \(opened ? "abre" : "NO abre")")
                    host.presentedViewController?.dismiss(animated: false)
                    spin(0.3)
                } else {
                    report.append("\(name) \(orientation): sin botón")
                }
                window.isHidden = true
            }
        }
        print("[T] karaoke: \(report)")
    }

    /// Con la música guardada no hay karaoke (la letra sincronizada y bajar la voz son de Unlimited).
    func testLocalMusicDoesNotOfferKaraoke() {
        let host = UIHostingController(rootView: CDPlayerView(player: LocalPlayer.shared))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = host
        window.makeKeyAndVisible()
        spin(0.6)
        XCTAssertNil(element(labeled: "Karaoke", in: host.view))
        XCTAssertNotNil(element(labeled: "A continuación", in: host.view), "La búsqueda de botones funciona")
        window.isHidden = true
    }
}
