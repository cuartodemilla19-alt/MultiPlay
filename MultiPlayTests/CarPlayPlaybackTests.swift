import XCTest
import UIKit
@testable import MultiPlay

/// CarPlay con el iPhone bloqueado: la app puede arrancar sin su ventana, y el reproductor de YouTube
/// tiene que seguir dentro de una para cargar y sonar.
final class CarPlayPlaybackTests: XCTestCase {
    private var originalSuperview: UIView?

    override func setUp() {
        super.setUp()
        originalSuperview = YouTubePlayer.shared.webView.superview
    }

    override func tearDown() {
        // Devuelve el reproductor a la ventana de la app para las demás pruebas.
        if let view = originalSuperview { view.addSubview(YouTubePlayer.shared.webView) }
        YouTubePlayer.shared.pause()
        super.tearDown()
    }

    func testThePlayerGetsAWindowWhenTheAppHasNone() {
        let player = YouTubePlayer.shared
        player.webView.removeFromSuperview()
        XCTAssertNil(player.webView.window, "Como al arrancar desde CarPlay con el iPhone bloqueado")
        player.ensureHosted()
        XCTAssertNotNil(player.webView.window, "El reproductor vuelve a estar en una ventana")
        player.ensureHosted()   // no hace nada si ya lo está
        XCTAssertNotNil(player.webView.window)
    }

    func testTappingASongInTheCarWithoutTheAppScreenStillHostsThePlayer() {
        let songs = (0..<2).map { i in
            YouTubeSong(id: "carplayab\(i)c", title: "Coche \(i)", artist: "Artista", album: "", duration: 180, thumbnail: "")
        }
        YouTubePlayer.shared.webView.removeFromSuperview()
        let rows = CarPlaySceneDelegate().youtubeRows(songs)
        var done = false
        rows[1].handler?(rows[1]) { done = true }
        XCTAssertTrue(done)
        XCTAssertEqual(YouTubePlayer.shared.current?.id, songs[1].id)
        XCTAssertTrue(YouTubePlayer.shared.wantsPlay)
        XCTAssertNotNil(YouTubePlayer.shared.webView.window, "Tocar en el coche coloca el reproductor antes de pedir que suene")
    }

    func testInTheCarItInsistsMoreBeforeSkipping() {
        XCTAssertEqual(YouTubePlayer.retryLimit(foreground: true), 1)
        XCTAssertGreaterThan(YouTubePlayer.retryLimit(foreground: false), YouTubePlayer.retryLimit(foreground: true))
    }

    func testTheLogIsKeptForLater() {
        Log.add("Prueba de registro guardado")
        let expectation = expectation(description: "guardado")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { expectation.fulfill() }
        wait(for: [expectation], timeout: 5)
        let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("registro.txt")
        let saved = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        XCTAssertTrue(saved.contains("Prueba de registro guardado"), "El registro sigue ahí aunque iOS cierre la app")
    }
}
