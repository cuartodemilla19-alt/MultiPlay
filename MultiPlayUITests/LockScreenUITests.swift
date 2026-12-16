import XCTest

/// Pantalla bloqueada real del simulador: qué controles muestra iOS en cada caso.
/// Diagnóstico: guarda capturas y la lista de elementos que hay en la pantalla bloqueada.
///
/// Escenarios (los arranca la app con `-mpScenario`, solo en compilaciones de desarrollo):
/// - native: audio de la propia app (como una canción del iPhone).
/// - nativeLike: lo mismo con el botón "Me gusta" activado.
/// - web: audio de WebKit (como YouTube), con los controles de la página.
/// - webAnchor: audio de WebKit con el ancla de silencio de la app.
/// - webLike: audio de WebKit con "Me gusta" activado.
final class LockScreenUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    func test1_native() { run("native") }
    func test2_nativeLike() { run("nativeLike") }
    func test3_web() { run("web") }
    func test4_webAnchor() { run("webAnchor") }
    func test5_webLike() { run("webLike") }

    private func run(_ scenario: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-mpScenario", scenario]
        app.launch()

        let button = app.buttons["miniPlayPause"]
        var state = "sin mini reproductor"
        let end = Date().addingTimeInterval(30)
        while Date() < end {
            if button.exists {
                state = (button.value as? String) ?? "?"
                if state == "playing" { break }
            }
            sleep(1)
        }
        print("[LOCK] \(scenario): estado en la app = \(state)")
        attach("\(scenario)-1-app")
        sleep(3)

        _ = XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        sleep(2)
        XCUIDevice.shared.press(.home)   // enciende la pantalla, sigue bloqueada
        sleep(4)
        attach("\(scenario)-2-bloqueada")

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let tree = springboard.debugDescription
        print("[LOCK-TREE \(scenario) BEGIN]\n\(tree)\n[LOCK-TREE \(scenario) END]")
        let text = XCTAttachment(string: tree)
        text.name = "\(scenario)-3-arbol"
        text.lifetime = .keepAlways
        add(text)

        let wanted = ["Next Track", "Previous Track", "Skip Forward", "Skip Back", "Like", "Me gusta",
                      "Track position", "Play", "Pause"]
        let shown = wanted.filter { springboard.descendants(matching: .any)[$0].exists }
        print("[LOCK] \(scenario): controles = \(shown)")

        XCUIDevice.shared.press(.home)   // desbloquea (el simulador no tiene código)
        sleep(1)
        app.terminate()
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
