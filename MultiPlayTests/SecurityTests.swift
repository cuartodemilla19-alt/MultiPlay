import XCTest
import WebKit
@testable import MultiPlay

/// Revisión de seguridad de Prisma (lista de 12 puntos): conexiones, reproductor web, archivos,
/// límites de peticiones y datos guardados.
final class SecurityTests: XCTestCase {

    // MARK: HTTPS

    func testOnlySecureConnectionsAreAllowed() {
        let ats = Bundle.main.object(forInfoDictionaryKey: "NSAppTransportSecurity") as? [String: Any]
        XCTAssertNotEqual(ats?["NSAllowsArbitraryLoads"] as? Bool, true, "La app no debe permitir conexiones sin cifrar")
        XCTAssertNotEqual(ats?["NSAllowsArbitraryLoadsInWebContent"] as? Bool, true)
        XCTAssertFalse(WebGuard.allowsImage(URL(string: "http://i.ytimg.com/vi/x/mqdefault.jpg")!))
        XCTAssertTrue(WebGuard.allowsImage(URL(string: "https://i.ytimg.com/vi/x/mqdefault.jpg")!))
        XCTAssertFalse(WebGuard.allowsImage(URL(string: "file:///etc/passwd")!))
    }

    // MARK: Reproductor web (ataques típicos)

    func testThePlayerCannotBeTakenElsewhere() {
        let page = YouTubePlayer.pageOrigin
        XCTAssertTrue(WebGuard.allowsNavigation(to: page, mainFrame: true))
        XCTAssertTrue(WebGuard.allowsNavigation(to: URL(string: "about:blank"), mainFrame: true))
        for bad in ["https://evil.example/", "http://localhost/", "https://www.youtube.com/watch?v=x",
                    "javascript:alert(1)", "itms-apps://apps.apple.com", "tel:123", "file:///", "data:text/html,hola"] {
            XCTAssertFalse(WebGuard.allowsNavigation(to: URL(string: bad), mainFrame: true), "Página principal: \(bad)")
        }
        // Dentro del reproductor, YouTube carga sus propios marcos por https.
        XCTAssertTrue(WebGuard.allowsNavigation(to: URL(string: "https://www.youtube-nocookie.com/embed/kJQP7kiw5Fk"), mainFrame: false))
        for bad in ["javascript:alert(1)", "itms-apps://apps.apple.com", "tel:123", "http://ads.example/", "data:text/html,x", "file:///"] {
            XCTAssertFalse(WebGuard.allowsNavigation(to: URL(string: bad), mainFrame: false), "Marco interno: \(bad)")
        }
        XCTAssertFalse(WebGuard.allowsNavigation(to: nil, mainFrame: true))
    }

    func testOnlyPrismaAndYouTubeCanTalkToTheApp() {
        XCTAssertTrue(WebGuard.trustsMessage(scheme: "https", host: "localhost"))
        XCTAssertTrue(WebGuard.trustsMessage(scheme: "https", host: "www.youtube-nocookie.com"))
        XCTAssertFalse(WebGuard.trustsMessage(scheme: "http", host: "localhost"))
        XCTAssertFalse(WebGuard.trustsMessage(scheme: "https", host: "googleads.g.doubleclick.net"))
        XCTAssertFalse(WebGuard.trustsMessage(scheme: "https", host: "youtube-nocookie.com.evil.example"))
        XCTAssertFalse(WebGuard.trustsMessage(scheme: "", host: ""))
    }

    func testSongIDsCannotCarryCode() {
        XCTAssertTrue(YouTubeSearch.isValidID("kJQP7kiw5Fk"))
        for bad in ["x'); alert(1); ('", "kJQP7kiw5F<", "", "../../etc", "kJQP7kiw5F\"", "id con espacios"] {
            XCTAssertFalse(YouTubeSearch.isValidID(bad), bad)
        }
    }

    /// Con el reproductor real: intentar llevarlo a otra web o abrir ventanas no hace nada, y la
    /// conexión con YouTube (con las comprobaciones de origen nuevas) sigue funcionando.
    @MainActor
    func testTheRealPlayerStaysOnPrismasPage() async throws {
        let player = YouTubePlayer.shared
        let deadline = Date().addingTimeInterval(40)
        while !player.isReady && Date() < deadline { try await Task.sleep(nanoseconds: 200_000_000) }
        print("[T] seguridad: reproductor listo con origen comprobado = \(player.isReady)")
        XCTAssertTrue(player.isReady, "El reproductor de YouTube no terminó de conectar con la app")

        let web = player.webView
        _ = try? await web.evaluateJavaScript("location.href = 'https://evil.example/'; 1")
        let popup = try? await web.evaluateJavaScript("window.open('https://evil.example/') === null")
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let host = try await web.evaluateJavaScript("location.host") as? String
        print("[T] seguridad: tras intentar salir, la página es \(host ?? "-"); ventana nueva bloqueada: \(popup as? Bool ?? false)")
        XCTAssertEqual(host, "localhost")
        XCTAssertEqual(popup as? Bool, true)
        XCTAssertEqual(web.url?.host, "localhost")
    }

    // MARK: Límite de intentos

    func testRequestsAreRateLimited() async {
        let limiter = RequestLimiter(limit: 3, per: 0.6)
        let start = Date()
        for _ in 0..<4 { await limiter.acquire() }
        let elapsed = Date().timeIntervalSince(start)
        let waits = await limiter.waits
        print("[T] seguridad: 4 peticiones con límite 3 cada 0,6 s tardaron \(String(format: "%.2f", elapsed)) s")
        XCTAssertGreaterThanOrEqual(elapsed, 0.5, "La cuarta petición debe esperar")
        XCTAssertGreaterThan(waits, 0)
    }

    // MARK: Archivos

    func testImportedFileNamesAreSafe() {
        XCTAssertEqual(WebGuard.safeFileName("Canción.mp3"), "Canción.mp3")
        XCTAssertEqual(WebGuard.safeFileName("../../Library/Preferences/x.plist"), "x.plist")
        XCTAssertEqual(WebGuard.safeFileName(".oculto.mp3"), "oculto.mp3")
        XCTAssertEqual(WebGuard.safeFileName(".."), "Canción")
        XCTAssertEqual(WebGuard.safeFileName(""), "Canción")
        XCTAssertFalse(WebGuard.safeFileName("a:b\\c.mp3").contains(":"))
        let long = WebGuard.safeFileName(String(repeating: "a", count: 300) + ".mp3")
        XCTAssertLessThanOrEqual(long.count, 120)
        XCTAssertTrue(long.hasSuffix(".mp3"))
    }

    func testOnlyFilesInTheMusicFolderCanBeDeleted() {
        let folder = LocalLibrary.musicFolder
        XCTAssertTrue(WebGuard.isInside(folder.appendingPathComponent("a.mp3"), folder: folder))
        XCTAssertFalse(WebGuard.isInside(folder.appendingPathComponent("../registro.txt"), folder: folder))
        XCTAssertFalse(WebGuard.isInside(folder, folder: folder))
        XCTAssertFalse(WebGuard.isInside(URL(fileURLWithPath: "/etc/hosts"), folder: folder))
    }

    // MARK: Claves y datos

    func testNoSecretsInsideTheApp() throws {
        let patterns = ["AIza[0-9A-Za-z_-]{30,}", "sk-[A-Za-z0-9]{20,}", "gh[pousr]_[A-Za-z0-9]{20,}",
                        "-----BEGIN [A-Z ]*PRIVATE KEY-----", "AKIA[0-9A-Z]{16}", "xox[bp]-[A-Za-z0-9-]{10,}"]
        let bundle = Bundle.main.bundleURL
        let files = FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .filter { ["js", "html", "json", "plist", "txt", "strings"].contains($0.pathExtension) } ?? []
        XCTAssertFalse(files.isEmpty)
        var found: [String] = []
        for file in files {
            guard let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) else { continue }
            for pattern in patterns where text.range(of: pattern, options: .regularExpression) != nil {
                found.append("\(file.lastPathComponent): \(pattern)")
            }
        }
        print("[T] seguridad: \(files.count) archivos revisados, claves encontradas: \(found.count)")
        XCTAssertEqual(found, [])
    }

    func testTheWebPlayerIsNotInspectable() {
        if #available(iOS 16.4, *) {
            XCTAssertFalse(YouTubePlayer.shared.webView.isInspectable)
        }
    }
}
