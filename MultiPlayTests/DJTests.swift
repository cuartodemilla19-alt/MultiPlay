import XCTest
@testable import MultiPlay

/// El DJ: de dónde parte, cómo mezcla y que explique por qué pone cada canción.
final class DJTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func song(_ n: Int, artist: String = "Artista") -> YouTubeSong {
        YouTubeSong(id: String(format: "dj%09d", n), title: "Canción \(n)", artist: artist, album: "",
                    duration: 200, thumbnail: "")
    }

    private func listen(_ n: Int, artist: String, hoursAgo: Double?, plays: Int = 1, skips: Int = 0,
                        liked: Bool = false) -> DJ.Listen {
        DJ.Listen(song: song(n, artist: artist), plays: plays, skips: skips,
                  last: hoursAgo.map { now.addingTimeInterval(-$0 * 3600) } ?? .distantPast, liked: liked)
    }

    func testRecentListensWeighMoreThanOldOnes() {
        let recent = listen(1, artist: "A", hoursAgo: 1)
        let old = listen(2, artist: "B", hoursAgo: 24 * 20, plays: 3)
        XCTAssertGreaterThan(DJ.score(recent, now: now), DJ.score(old, now: now))
        // Una favorita que no suena hace tiempo sigue contando.
        let liked = listen(3, artist: "C", hoursAgo: nil, liked: true)
        XCTAssertGreaterThan(DJ.score(liked, now: now), DJ.score(old, now: now))
        // Lo que saltas resta.
        XCTAssertLessThan(DJ.score(listen(4, artist: "D", hoursAgo: 1, plays: 2, skips: 2), now: now),
                          DJ.score(recent, now: now))
    }

    func testSeedsStartFromTheSessionThenRecentAndVaryArtists() {
        let listens = [
            listen(1, artist: "Rosalía", hoursAgo: 0.5),
            listen(2, artist: "Rosalía", hoursAgo: 0.6),          // mismo artista: no repite
            listen(3, artist: "Bad Bunny", hoursAgo: 30),
            listen(4, artist: "Karol G", hoursAgo: nil, liked: true),
            listen(5, artist: "Saltada", hoursAgo: 0.2, plays: 2, skips: 3),   // la saltas: fuera
            listen(6, artist: "Oculta", hoursAgo: 0.1),
        ]
        let session = [song(9, artist: "Sesión")]
        let seeds = DJ.seeds(listens: listens, session: session, unwanted: [song(6).id], now: now, limit: 4)
        XCTAssertEqual(seeds.map(\.song.id), [song(9).id, song(1).id, song(4).id, song(3).id])
        XCTAssertEqual(seeds[0].why, "Porque te está gustando «Canción 9»")
        XCTAssertEqual(seeds[1].why, "Porque escuchaste «Canción 1» hace un rato")
        XCTAssertEqual(seeds[2].why, "Porque te gusta «Canción 4»")
        XCTAssertEqual(seeds[3].why, "Porque escuchaste «Canción 3» estos días")
    }

    func testMixesNewSongsWithAFavoriteEveryFewAndExplainsWhy() {
        let seeds = [DJ.Seed(song: song(1, artist: "S1"), why: "Porque A"), DJ.Seed(song: song(2, artist: "S2"), why: "Porque B")]
        let radios = [
            (100..<120).map { song($0, artist: "Artista \($0 % 7)") },
            (200..<220).map { song($0, artist: "Otro \($0 % 5)") },
        ]
        let favorite = song(50, artist: "Favorito")
        let familiar = [DJ.Pick(song: favorite, reason: "Una de tus favoritas", kind: .favorite)]
            + (51..<55).map { DJ.Pick(song: song($0, artist: "Fav \($0)"), reason: "Una de tus favoritas", kind: .favorite) }
        // Las favoritas están en `exclude` (para que no salgan como «nuevas») y aun así se intercalan.
        let exclude: Set<String> = Set(familiar.map(\.song.id)).union([song(100).id])
        let mix = DJ.mix(radios: radios, seeds: seeds, familiar: familiar, mood: .balanced, exclude: exclude,
                         avoidArtists: ["otro 1"], limit: 16)

        XCTAssertEqual(mix.count, 16)
        XCTAssertEqual(Set(mix.map(\.id)).count, mix.count, "Sin repetir")
        XCTAssertFalse(mix.contains { $0.song.id == song(100).id }, "Lo excluido no suena")
        XCTAssertFalse(mix.contains { $0.song.artist == "Otro 1" }, "Ni el artista que saltaste")
        for (i, pick) in mix.enumerated() {
            let shouldBeFamiliar = (i + 1) % DJ.Mood.balanced.familiarEvery == 0
            XCTAssertEqual(pick.kind == .favorite, shouldBeFamiliar, "Posición \(i + 1)")
            XCTAssertFalse(pick.reason.isEmpty)
            if i > 0 { XCTAssertNotEqual(pick.song.artist, mix[i - 1].song.artist, "Mismo artista seguido en \(i)") }
        }
        var perArtist: [String: Int] = [:]
        for pick in mix { perArtist[pick.song.artist, default: 0] += 1 }
        XCTAssertLessThanOrEqual(perArtist.values.max() ?? 0, 2)
        XCTAssertTrue(mix.contains { $0.reason == "Porque A" } && mix.contains { $0.reason == "Porque B" },
                      "Se turna entre las semillas")

        let discover = DJ.mix(radios: radios, seeds: seeds, familiar: familiar, mood: .discover, exclude: exclude, limit: 16)
        let familiarMood = DJ.mix(radios: radios, seeds: seeds, familiar: familiar, mood: .familiar, exclude: exclude, limit: 10)
        XCTAssertLessThan(discover.filter { $0.kind == .favorite }.count, mix.filter { $0.kind == .favorite }.count)
        XCTAssertEqual(familiarMood.filter { $0.kind == .favorite }.count, 5)
    }

    func testKeepsGoingWithFavoritesWhenYouTubeGivesNothing() {
        let familiar = (1...3).map { DJ.Pick(song: song($0, artist: "F\($0)"), reason: "Una de tus favoritas", kind: .favorite) }
        let mix = DJ.mix(radios: [[]], seeds: [], familiar: familiar, mood: .discover, exclude: [], limit: 8)
        XCTAssertEqual(mix.map(\.song.id), familiar.map(\.song.id))
    }

    func testListensJoinStatsRecentAndFavorites() {
        let played = ListeningStats.Entry(song: song(1, artist: "A"), plays: 4, skips: 0, last: now.addingTimeInterval(-600))
        let listens = DJ.listens(entries: [played], favorites: [song(1, artist: "A"), song(3, artist: "C")],
                                 recent: [song(1, artist: "A"), song(2, artist: "B")], now: now)
        let byID = Dictionary(uniqueKeysWithValues: listens.map { ($0.song.id, $0) })
        XCTAssertEqual(byID.count, 3)
        XCTAssertEqual(byID[song(1).id]?.plays, 4)
        XCTAssertEqual(byID[song(1).id]?.liked, true)
        XCTAssertEqual(byID[song(2).id]?.liked, false)
        XCTAssertEqual(byID[song(3).id]?.last, .distantPast)
        // Las favoritas que no sonaron hace poco se pueden intercalar.
        let familiar = DJ.familiar(listens: listens, unwanted: [], now: now)
        XCTAssertEqual(familiar.map(\.song.id), [song(3).id])
    }

    func testTheDJSaysWhatComesNext() {
        let pick = DJ.Pick(song: song(7, artist: "Rauw Alejandro"), reason: "Porque te gusta «Canción 1»", kind: .discovery)
        XCTAssertEqual(DJ.line(for: pick, first: true, mood: .discover, variant: 1),
                       "¡Hola! ¿Qué más? Soy tu DJ. Hoy te tengo música nueva para ti. Arrancamos con «Canción 7», de Rauw Alejandro.")
        XCTAssertTrue(DJ.line(for: pick, first: false, mood: .balanced, variant: 3)
            .hasPrefix("Porque te gusta «Canción 1». "))
    }

    func testMoodAndVoiceAreRemembered() throws {
        let suite = "dj-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = YouTubeLibrary(defaults: defaults)
        let stats = ListeningStats(defaults: defaults)
        let dj = DJ(library: library, stats: stats, defaults: defaults)
        XCTAssertEqual(dj.mood, .balanced)
        XCTAssertFalse(dj.voice)
        XCTAssertFalse(dj.hasTaste)
        dj.mood = .discover
        dj.voice = true
        let again = DJ(library: library, stats: stats, defaults: defaults)
        XCTAssertEqual(again.mood, .discover)
        XCTAssertTrue(again.voice)
    }
}

/// Con YouTube de verdad: el DJ arma una tanda a partir de una canción escuchada hace poco.
final class DJLiveTests: XCTestCase {
    func testBuildsARealSetFromWhatYouHeard() async throws {
        let now = Date()
        let heard = YouTubeSong(id: "kJQP7kiw5Fk", title: "Despacito", artist: "Luis Fonsi", album: "", duration: 229, thumbnail: "")
        let listens = [DJ.Listen(song: heard, plays: 2, skips: 0, last: now.addingTimeInterval(-1200), liked: false)]
        let seeds = DJ.seeds(listens: listens, session: [], unwanted: [], now: now)
        XCTAssertEqual(seeds.first?.why, "Porque escuchaste «Despacito» hace un rato")
        let radio = try await YouTubeSearch.radio(for: heard.id)
        let mix = DJ.mix(radios: [radio], seeds: seeds, familiar: [], mood: .discover, exclude: [heard.id])
        print("[T] DJ: \(mix.count) canciones, p. ej. \(mix.prefix(3).map { "\($0.song.title) — \($0.song.artist)" })")
        XCTAssertGreaterThanOrEqual(mix.count, 8)
        XCTAssertFalse(mix.contains { $0.song.id == heard.id })
    }
}

/// La voz del DJ: mujer colombiana, la más natural que haya en el iPhone.
final class DJVoiceTests: XCTestCase {
    private func voice(_ id: String, _ language: String, female: Bool?, quality: Int = 0) -> DJVoice.Candidate {
        DJVoice.Candidate(identifier: id, name: id, language: language, female: female, quality: quality)
    }

    func testPrefersAColombianWoman() {
        let voices = [
            voice("es-ES-f-premium", "es-ES", female: true, quality: 2),
            voice("es-MX-f-premium", "es-MX", female: true, quality: 2),
            voice("es-CO-m", "es-CO", female: false, quality: 1),
            voice("es-CO-f", "es-CO", female: true),
            voice("en-US-f", "en-US", female: true, quality: 2)
        ]
        XCTAssertEqual(DJVoice.best(voices)?.identifier, "es-CO-f", "Colombia y mujer, aunque haya otras de más calidad")
        let better = voices + [voice("es-CO-f-mejorada", "es-CO", female: true, quality: 1)]
        XCTAssertEqual(DJVoice.best(better)?.identifier, "es-CO-f-mejorada", "Entre las colombianas, la mejor")
    }

    func testWithoutColombiaUsesTheClosestLatinWoman() {
        let voices = [
            voice("es-ES-f", "es-ES", female: true, quality: 1),
            voice("es-MX-m", "es-MX", female: false, quality: 2),
            voice("es-MX-f", "es-MX", female: true),
            voice("com.apple.eloquence.es-MX.Flo", "es-MX", female: true, quality: 1)
        ]
        XCTAssertEqual(DJVoice.best(voices)?.identifier, "es-MX-f", "Latina y de mujer; nada de voces de efectos")
        XCTAssertNil(DJVoice.best([voice("en", "en-US", female: true)]), "Sin español no hay voz")
        XCTAssertTrue(DJVoice.canImprove(voices[2]))
        XCTAssertFalse(DJVoice.canImprove(voice("co", "es-CO", female: true, quality: 1)))
    }

    func testSpeaksPhraseByPhrase() {
        XCTAssertEqual(DJVoice.phrases("¡Hola! ¿Qué más? Soy tu DJ. Arrancamos con «Bailando», de Enrique Iglesias."),
                       ["¡Hola!", "¿Qué más?", "Soy tu DJ.", "Arrancamos con «Bailando», de Enrique Iglesias."])
        XCTAssertEqual(DJVoice.phrases("Pilas con esta: «Tusa»"), ["Pilas con esta:", "«Tusa»"])
        XCTAssertEqual(DJVoice.phrases(""), [])
    }

    /// Qué voces en español hay en este iPhone de pruebas y cuál elegiría el DJ.
    func testPicksARealSpanishVoiceHere() {
        let spanish = DJVoice.candidates().filter { $0.language.hasPrefix("es") }
        print("[T] voces en español: \(spanish.map { "\($0.name) \($0.language) \($0.female == true ? "mujer" : $0.female == false ? "hombre" : "?") q\($0.quality)" })")
        let chosen = DJVoice.chosen
        print("[T] voz del DJ: \(DJVoice.describe(chosen))")
        if !spanish.isEmpty { XCTAssertNotNil(chosen) }
    }
}
