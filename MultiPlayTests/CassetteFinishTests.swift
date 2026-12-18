import XCTest
import SwiftUI
import UIKit
@testable import MultiPlay

/// Acabados del casete: que todos se lean bien y que los negros OLED sean negro puro.
final class CassetteFinishTests: XCTestCase {
    private func rgb(_ color: Color) -> (Double, Double, Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }

    /// Luminancia relativa (WCAG).
    private func luminance(_ color: Color) -> Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let (r, g, b) = rgb(color)
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    private func contrast(_ a: Color, _ b: Color) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private func distance(_ a: Color, _ b: Color) -> Double {
        let (r1, g1, b1) = rgb(a), (r2, g2, b2) = rgb(b)
        return sqrt(pow(r1 - r2, 2) + pow(g1 - g2, 2) + pow(b1 - b2, 2))
    }

    func testEveryFinishIsReadable() {
        for finish in AppSettings.CassetteFinish.allCases {
            let skin = CassetteSkin(finish)
            XCTAssertGreaterThan(contrast(skin.lcdText, skin.lcdBack), 4.5, "\(finish.title): pantalla")
            XCTAssertGreaterThan(contrast(skin.keyInk, skin.keyFace), 2.2, "\(finish.title): teclas")
            XCTAssertGreaterThan(contrast(skin.ink, skin.top), 3.0, "\(finish.title): logotipo")
            // Un botón encendido tiene que distinguirse de uno apagado.
            XCTAssertGreaterThan(distance(skin.playLit, skin.keyInk), 0.3, "\(finish.title): encendido")
            XCTAssertGreaterThan(distance(skin.playLit, skin.keyFace), 0.3, "\(finish.title): PLAY hundido")
        }
    }

    func testOLEDFinishesArePureBlack() {
        let oled = AppSettings.CassetteFinish.allCases.filter(\.isOLED)
        XCTAssertEqual(oled.count, 4)
        XCTAssertTrue(oled.contains(.oledRed))
        for finish in oled {
            let skin = CassetteSkin(finish)
            XCTAssertTrue(skin.oled, finish.title)
            for color in [skin.top, skin.bottom, skin.lcdBack] {
                let (r, g, b) = rgb(color)
                XCTAssertEqual(r + g + b, 0, accuracy: 0.001, "\(finish.title): el negro tiene que ser puro")
            }
        }
        let red = rgb(CassetteSkin(.oledRed).lcdText)
        XCTAssertGreaterThan(red.0, 0.9)
        XCTAssertLessThan(red.1, 0.3, "Negro OLED · rojo: pantalla en rojo")
        XCTAssertFalse(CassetteSkin(.silver).oled)
    }

    func testTitlesAreUniqueAndTheChoiceIsRemembered() throws {
        let titles = AppSettings.CassetteFinish.allCases.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count)
        let suite = "finish-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        AppSettings(defaults: defaults).cassetteFinish = .oledRed
        XCTAssertEqual(AppSettings(defaults: defaults).cassetteFinish, .oledRed)
    }
}
