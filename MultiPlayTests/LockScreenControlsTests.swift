import MediaPlayer
import XCTest
@testable import MultiPlay

/// Controles de la pantalla bloqueada (barra, siguiente, anterior) y lista sugerida.
final class LockScreenControlsTests: XCTestCase {
    private let youtubeSong = MediaItem(kind: .youtube, ref: "dQw4w9WgXcQ", title: "Canción de YouTube",
                                        artist: "Artista", duration: 212)
    private let suggestedA = MediaItem(kind: .youtube, ref: "kJQP7kiw5Fk", title: "Sugerida A",
                                       artist: "Otro", duration: 230)
    private let suggestedB = MediaItem(kind: .youtube, ref: "JGwWNGJdvx8", title: "Sugerida B",
                                       artist: "Otro", duration: 240)

    private var player: Player { .shared }
    private var youtube: YouTubeController { .shared }
    private var router: AudioRouter { .shared }
    private var savedAutoRadio = true
    private var savedProvider: ((MediaItem) async -> [MediaItem])?

    override class func setUp() {
        super.setUp()
        RunLoop.main.run(until: Date().addingTimeInterval(2))
    }

    override func setUp() {
        super.setUp()
        savedAutoRadio = player.autoRadio
        savedProvider = player.suggestionProvider
        // Sugeridas fijas, sin depender de internet.
        let a = suggestedA, b = suggestedB
        player.suggestionProvider = { _ in [a, b] }
        youtube.stopBackend()
        router.activate(.player)
        player.pause()
    }

    override func tearDown() {
        player.autoRadio = savedAutoRadio
        if let savedProvider { player.suggestionProvider = savedProvider }
        youtube.stopBackend()
        router.activate(.player)
        super.tearDown()
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    private func report(playing: Bool, vid: String) -> [String: Any] {
        [
            "title": "Vídeo", "artist": "Canal", "artwork": "",
            "currentTime": 30.0, "duration": 212.0,
            "paused": !playing, "ended": false, "vid": vid, "error": "",
            "ad": false, "hold": false, "muted": false,
            "gesture": false, "gestureAt": 0.0, "eqSilent": false, "blocked": 0
        ]
    }

    // MARK: - Botones de la pantalla bloqueada

    func testLockScreen_showsNextAndPreviousNotSkip() {
        player.play([youtubeSong], from: "Prueba")
        let c = MPRemoteCommandCenter.shared()
        XCTAssertTrue(c.nextTrackCommand.isEnabled, "Siguiente debe estar activo")
        XCTAssertTrue(c.previousTrackCommand.isEnabled, "Anterior debe estar activo")
        XCTAssertTrue(c.changePlaybackPositionCommand.isEnabled, "La barra debe poder arrastrarse")
        XCTAssertFalse(c.skipForwardCommand.isEnabled, "Los botones de ±15 s taparían Siguiente/Anterior")
        XCTAssertFalse(c.skipBackwardCommand.isEnabled)
    }

    func testLockScreenScrub_movesSong() {
        player.play([youtubeSong], from: "Prueba")
        youtube.receive(report(playing: true, vid: youtubeSong.ref))
        youtube.receive(["remote": "seekto", "time": 95.0])
        XCTAssertEqual(player.elapsed, 95, accuracy: 0.5, "Arrastrar la barra debe mover la canción")
    }

    // MARK: - Siguiente al final de la cola → sugeridas

    func testNextAtEndOfQueue_playsSuggestion_evenWithoutAutoplay() {
        player.autoRadio = false
        player.play([youtubeSong], from: "Prueba")
        waitUntil { player.suggestions.count == 2 }
        XCTAssertEqual(player.suggestions.map(\.id), [suggestedA.id, suggestedB.id])

        youtube.receive(["remote": "nexttrack"])
        XCTAssertEqual(player.current?.id, suggestedA.id, "Siguiente en la última canción debe pasar a una sugerida")
        XCTAssertTrue(player.wantsToPlay)
    }

    func testNextWhileSuggestionsLoading_waitsAndPlays() {
        let a = suggestedA
        player.suggestionProvider = { _ in
            try? await Task.sleep(nanoseconds: 600_000_000)
            return [a]
        }
        player.play([youtubeSong], from: "Prueba")
        youtube.receive(["remote": "nexttrack"])
        waitUntil { player.current?.id == a.id }
        XCTAssertEqual(player.current?.id, a.id, "Cuando llegan las sugeridas, debe pasar a la primera")
    }

    func testPreviousAfterSuggestion_goesBack() {
        player.play([youtubeSong], from: "Prueba")
        waitUntil { !player.suggestions.isEmpty }
        router.next()
        XCTAssertEqual(player.current?.id, suggestedA.id)
        router.previous()
        XCTAssertEqual(player.current?.id, youtubeSong.id, "Anterior debe volver a la canción de antes")
    }

    func testSongEnds_withoutAutoplay_stops() {
        player.autoRadio = false
        player.play([youtubeSong], from: "Prueba")
        waitUntil { !player.suggestions.isEmpty }
        player.backendFinished(.youtube, id: youtubeSong.id)
        XCTAssertEqual(player.current?.id, youtubeSong.id, "Sin reproducción automática se para al acabar")
        XCTAssertFalse(player.wantsToPlay)
    }

    func testSongEnds_withAutoplay_continuesWithSuggestion() {
        player.autoRadio = true
        player.play([youtubeSong], from: "Prueba")
        waitUntil { !player.suggestions.isEmpty }
        player.backendFinished(.youtube, id: youtubeSong.id)
        XCTAssertEqual(player.current?.id, suggestedA.id)
    }

    // MARK: - Lista sugerida

    func testSuggestions_excludeQueuedSongs() {
        let a = suggestedA, song = youtubeSong
        player.suggestionProvider = { _ in [song, a, a] }
        player.play([youtubeSong], from: "Prueba")
        waitUntil { !player.suggestions.isEmpty }
        XCTAssertEqual(player.suggestions.map(\.id), [suggestedA.id], "Sin repetidas ni la que ya suena")
    }

    func testPlaySuggestion_playsItNow() {
        player.play([youtubeSong], from: "Prueba")
        waitUntil { player.suggestions.count == 2 }
        player.playSuggestion(suggestedB)
        XCTAssertEqual(player.current?.id, suggestedB.id)
    }

    func testQueueSuggestion_addsToUpNext() {
        player.play([youtubeSong], from: "Prueba")
        waitUntil { player.suggestions.count == 2 }
        player.queueSuggestion(suggestedB)
        XCTAssertEqual(player.upNext.map(\.id), [suggestedB.id])
        XCTAssertFalse(player.suggestions.contains(suggestedB))
    }

    func testSuggestionTitle_mentionsSong() {
        player.play([youtubeSong], from: "Prueba")
        XCTAssertEqual(player.suggestionsTitle, "Parecidas a «Canción de YouTube»")
    }

    func testMerge_interleavesLibrarySongs() {
        let online = (1...4).map { MediaItem(kind: .youtube, ref: "o\($0)", title: "o\($0)", artist: "") }
        let local = (1...2).map { MediaItem(kind: .url, ref: "l\($0)", title: "l\($0)", artist: "") }
        let merged = SuggestionMix.merge(online: online, local: local).map(\.title)
        XCTAssertEqual(merged, ["o1", "o2", "l1", "o3", "o4", "l2"])
    }

    func testSameArtist_acrossSources() {
        let n = SuggestionMix.normalized
        XCTAssertEqual(n("Bad Bunny - Topic"), n("bad bunny"))
        XCTAssertEqual(n("BadBunnyVEVO"), n("Bad Bunny"))
        XCTAssertEqual(n("Artista desconocido"), "")
    }

    // MARK: - Botón de la página (WebKit) → app

    /// Lo que hace WebKit al arrastrar la barra de la pantalla bloqueada: llega a la app.
    func testPageSeek_reachesApp() {
        player.play([youtubeSong], from: "Prueba")
        let html = "<!doctype html><html><body><video id=\"t\" playsinline></video></body></html>"
        youtube.webView.loadHTMLString(html, baseURL: URL(string: "https://m.youtube.com/mp-test"))
        var ready = false
        let end = Date().addingTimeInterval(10)
        while !ready && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            var done = false
            youtube.webView.evaluateJavaScript("typeof window.__mpRemote === 'function'") { value, _ in
                ready = (value as? Bool) == true
                done = true
            }
            waitUntil { done }
        }
        XCTAssertTrue(ready, "No cargó la página de prueba")
        youtube.webView.evaluateJavaScript("window.__mpRemote('seekto', { seekTime: 42 }); true", completionHandler: nil)
        waitUntil { abs(player.elapsed - 42) < 0.5 }
        XCTAssertEqual(player.elapsed, 42, accuracy: 0.5)
    }
}
