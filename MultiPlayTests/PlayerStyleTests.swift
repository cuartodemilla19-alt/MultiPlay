import XCTest
import SwiftUI
import UIKit
@testable import MultiPlay

/// Las vistas del reproductor: moderna, casete, CD y minimalista.
final class PlayerStyleTests: XCTestCase {
    func testFourStylesAreOfferedAndRemembered() throws {
        let styles = AppSettings.PlayerStyle.allCases
        XCTAssertEqual(styles, [.modern, .cassette, .cd, .minimal])
        XCTAssertEqual(Set(styles.map(\.title)).count, styles.count)
        XCTAssertFalse(AppSettings.PlayerStyle.modern.isFullScreen, "La moderna se abre como hoja")
        XCTAssertTrue(AppSettings.PlayerStyle.cd.isFullScreen && AppSettings.PlayerStyle.minimal.isFullScreen)
        for style in styles { XCTAssertNotNil(UIImage(systemName: style.icon), style.icon) }

        let suite = "style-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        for style in [AppSettings.PlayerStyle.cd, .minimal] {
            AppSettings(defaults: defaults).playerStyle = style
            XCTAssertEqual(AppSettings(defaults: defaults).playerStyle, style)
        }
    }

    func testTheDiscSpinsUpAndSlowsDownGradually() {
        var speed = 0.0
        for _ in 0..<6 { speed = DiscMotor.approach(speed, playing: true, dt: 1.0 / 60) }
        XCTAssertGreaterThan(speed, 0)
        XCTAssertLessThan(speed, DiscMotor.playSpeed * 0.9, "No arranca de golpe")
        for _ in 0..<120 { speed = DiscMotor.approach(speed, playing: true, dt: 1.0 / 60) }
        XCTAssertEqual(speed, DiscMotor.playSpeed, accuracy: 1, "A los 2 s gira a su velocidad")
        let full = speed
        for _ in 0..<6 { speed = DiscMotor.approach(speed, playing: false, dt: 1.0 / 60) }
        XCTAssertGreaterThan(speed, full * 0.6, "Al pausar tarda en pararse")
        for _ in 0..<300 { speed = DiscMotor.approach(speed, playing: false, dt: 1.0 / 60) }
        XCTAssertLessThan(speed, 1)
    }

    func testTurningTheDiscByHandTakesTheShortWay() {
        XCTAssertEqual(DiscMotor.shortestTurn(from: 170, to: -170), 20, accuracy: 0.001)
        XCTAssertEqual(DiscMotor.shortestTurn(from: -170, to: 170), -20, accuracy: 0.001)
        XCTAssertEqual(DiscMotor.shortestTurn(from: 10, to: 40), 30, accuracy: 0.001)
        let motor = DiscMotor()
        motor.turn(by: 350)
        motor.turn(by: 20)
        XCTAssertEqual(motor.angle, 10, accuracy: 0.001)
    }

    /// Las dos vistas nuevas se dibujan de pie y de costado sin fallar.
    func testNewPlayersDrawInBothOrientations() {
        for size in [CGSize(width: 393, height: 852), CGSize(width: 852, height: 393)] {
            for view in [AnyView(CDPlayerView(player: LocalPlayer.shared)), AnyView(MinimalPlayerView(player: LocalPlayer.shared))] {
                let host = UIHostingController(rootView: view)
                let window = UIWindow(frame: CGRect(origin: .zero, size: size))
                window.rootViewController = host
                window.makeKeyAndVisible()
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
                let fitted = host.sizeThatFits(in: size)
                XCTAssertGreaterThan(fitted.width, 0)
                XCTAssertGreaterThan(fitted.height, 0)
                window.isHidden = true
            }
        }
    }
}
