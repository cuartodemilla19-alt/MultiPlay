import XCTest

/// Recorrido por la app real, como lo haría el usuario. Se ejecuta en iPhone y en iPad.
/// - Las pestañas se abren, el distintivo de versión se ve y la pestaña YouTube muestra el reproductor.
/// - Con una canción tipo YouTube (sonido de WebKit) y una del iPhone: play y pausa desde la app.
final class SmokeUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testTabsBadgeAndYouTubeMusic() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["versionBadge"].waitForExistence(timeout: 15),
                      "Inicio: se ve el distintivo de versión")

        openTab("Buscar", in: app)
        XCTAssertTrue(waitAny([app.searchFields.firstMatch, app.textFields.firstMatch], timeout: 10),
                      "Buscar: hay un campo de búsqueda")

        openTab("Biblioteca", in: app)
        sleep(1)

        openTab("YouTube", in: app)
        let search = app.textFields["youtubeMusicSearch"]
        XCTAssertTrue(search.waitForExistence(timeout: 10), "YouTube: el modo Música muestra el buscador")
        XCTAssertTrue(app.descendants(matching: .any)["youtubeModeSwitch"].exists, "YouTube: selector Canción | Vídeo")

        app.buttons["youtubeSectionExplore"].tap()
        sleep(2)
        XCTAssertFalse(search.exists, "Explorar: se ve la web en lugar del buscador")
        app.buttons["youtubeSectionMusic"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5), "Música: vuelve el reproductor")
        attach(app, "pestaña-youtube")
    }

    /// Canción con el sonido de WebKit (como las de YouTube), en modo Canción.
    func testYouTubeLikeSong_playPause() { playPause(scenario: "web") }

    /// Canción guardada en el iPhone.
    func testDeviceSong_playPause() { playPause(scenario: "native") }

    // MARK: - Ayudas

    private func playPause(scenario: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-mpScenario", scenario]
        app.launch()
        let button = app.buttons["miniPlayPause"]
        XCTAssertTrue(waitValue(button, "playing", timeout: 40), "\(scenario): la canción empieza a sonar")
        attach(app, "\(scenario)-sonando")
        button.tap()
        XCTAssertTrue(waitValue(button, "paused", timeout: 10), "\(scenario): pausa")
        button.tap()
        XCTAssertTrue(waitValue(button, "playing", timeout: 15), "\(scenario): vuelve a sonar")
    }

    private func openTab(_ name: String, in app: XCUIApplication) {
        let inBar = app.tabBars.buttons[name]
        if inBar.waitForExistence(timeout: 5) {
            inBar.tap()
        } else {
            // iPad (iOS 18): las pestañas están arriba y no siempre como "tab bar".
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), "No se encuentra la pestaña \(name)")
            button.tap()
        }
    }

    private func waitValue(_ element: XCUIElement, _ value: String, timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if element.exists, (element.value as? String) == value { return true }
            sleep(1)
        }
        return false
    }

    private func waitAny(_ elements: [XCUIElement], timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if elements.contains(where: { $0.exists }) { return true }
            sleep(1)
        }
        return false
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
