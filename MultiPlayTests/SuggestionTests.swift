import XCTest
@testable import MultiPlay

/// Sugerencias mientras escribes y la física de las bobinas del casete.
final class SuggestionTests: XCTestCase {
    private func item(_ columns: [String], videoID: String? = nil, browse: Bool = false) -> [String: Any] {
        var renderer: [String: Any] = [
            "flexColumns": columns.map { ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": $0]]]]] },
            "thumbnail": ["musicThumbnailRenderer": ["thumbnail": ["thumbnails": [["url": "https://lh3.googleusercontent.com/x=w60-h60"]]]]]
        ]
        if let videoID { renderer["navigationEndpoint"] = ["watchEndpoint": ["videoId": videoID]] }
        if browse { renderer["navigationEndpoint"] = ["browseEndpoint": ["browseId": "UC123"]] }
        return ["musicResponsiveListItemRenderer": renderer]
    }

    func testSuggestionsAreParsed() {
        let json: [String: Any] = ["contents": [
            ["searchSuggestionsSectionRenderer": ["contents": [
                ["searchSuggestionRenderer": ["suggestion": ["runs": [["text": "bad bu"], ["text": "nny"]]]]],
                ["searchSuggestionRenderer": ["suggestion": ["runs": [["text": "bad bunny dtmf"]]]]]
            ]]],
            ["searchSuggestionsSectionRenderer": ["contents": [
                item(["Bad Bunny", "148 M usuarios mensuales"], browse: true),
                item(["NUEVAYoL", "Canción • Bad Bunny • 551 M reproducciones", "DeBÍ TiRAR MáS FOToS"], videoID: "WdSGEvDGZAo"),
                item(["DeBÍ TiRAR MáS FOToS", "Álbum • Bad Bunny • 2025"], browse: true)
            ]]]
        ]]
        let s = YouTubeSearch.parseSuggestions(json)
        XCTAssertEqual(s.texts, ["bad bunny", "bad bunny dtmf"])
        XCTAssertEqual(s.artists, ["Bad Bunny"], "Los álbumes no se proponen como artista")
        XCTAssertEqual(s.songs.count, 1)
        XCTAssertEqual(s.songs.first?.id, "WdSGEvDGZAo")
        XCTAssertEqual(s.songs.first?.artist, "Bad Bunny", "Sin «Canción» ni las reproducciones")
        XCTAssertEqual(s.songs.first?.album, "DeBÍ TiRAR MáS FOToS")
        XCTAssertTrue(YouTubeSearch.parseSuggestions([:]).isEmpty)
    }

    func testRealSuggestionsWhileTyping() async throws {
        let s = try await YouTubeSearch.suggestions("despac")
        print("[T] sugerencias: \(s.texts.prefix(4)) · canciones: \(s.songs.prefix(2).map { "\($0.title) — \($0.artist)" })")
        XCTAssertFalse(s.texts.isEmpty, "YouTube Music no dio sugerencias")
        XCTAssertTrue(s.texts.contains { $0.lowercased().hasPrefix("despac") })
    }

    func testReelsShareTheTapeLikeARealCassette() {
        let start = ReelMotor.radii(0), middle = ReelMotor.radii(0.5), end = ReelMotor.radii(1)
        XCTAssertEqual(start.left, ReelMotor.full, accuracy: 0.0001, "Al empezar, toda la cinta está a la izquierda")
        XCTAssertEqual(start.right, ReelMotor.hub, accuracy: 0.0001)
        XCTAssertEqual(end.left, ReelMotor.hub, accuracy: 0.0001)
        XCTAssertEqual(end.right, ReelMotor.full, accuracy: 0.0001)
        XCTAssertEqual(middle.left, middle.right, accuracy: 0.0001)
        // La cantidad de cinta (área) se conserva: lo que sale de una bobina entra en la otra.
        let area = { (r: (left: Double, right: Double)) in r.left * r.left + r.right * r.right }
        XCTAssertEqual(area(start), area(ReelMotor.radii(0.3)), accuracy: 0.0001)
        XCTAssertEqual(ReelMotor.radii(-1).left, ReelMotor.full, accuracy: 0.0001, "Fuera de rango no rompe nada")
    }

    func testPinkFinishExists() {
        XCTAssertEqual(AppSettings.CassetteFinish.pink.title, "Rosa")
    }
}
