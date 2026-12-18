import CarPlay
import XCTest
@testable import MultiPlay

/// Me gusta, lo más escuchado, búsquedas recientes, listas, «Para ti», voz y CarPlay.
final class TasteTests: XCTestCase {
    private let suite = "TasteTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func song(_ n: Int, artist: String = "Artista") -> YouTubeSong {
        YouTubeSong(id: String(format: "song%07d", n), title: "Canción \(n)", artist: artist, album: "",
                    duration: 200, thumbnail: "")
    }

    // MARK: - Me gusta

    func testLocalLikesAreRemembered() {
        let likes = LocalLikes(defaults: defaults)
        let s = Song(source: .file("a.mp3"), title: "A", artist: "B", duration: 10, url: nil)
        XCTAssertFalse(likes.isLiked(s))
        likes.toggle(s)
        XCTAssertTrue(likes.isLiked(s))
        XCTAssertTrue(LocalLikes(defaults: defaults).isLiked(s), "Me gusta se guarda")
        likes.toggle(s)
        XCTAssertFalse(LocalLikes(defaults: defaults).isLiked(s))
    }

    // MARK: - Lo más escuchado

    func testStatsRankTopSongsAndArtists() {
        let stats = ListeningStats(defaults: defaults)
        let a = song(1, artist: "Shakira"), b = song(2, artist: "Shakira"), c = song(3, artist: "Juanes"), d = song(4)
        for _ in 0..<5 { stats.played(a) }
        for _ in 0..<3 { stats.played(c) }
        stats.played(b)
        for _ in 0..<3 { stats.played(d); stats.skipped(d) }   // siempre la saltas

        XCTAssertEqual(stats.topSongs.map(\.id), [a.id, c.id], "Ordenadas por veces; sin las de una vez ni las saltadas")
        XCTAssertEqual(stats.topArtists.first?.name, "Shakira")
        XCTAssertTrue(stats.unwanted.contains(d.id), "Las que siempre saltas no se sugieren")
        XCTAssertFalse(stats.unwanted.contains(a.id))

        let reopened = ListeningStats(defaults: defaults)
        XCTAssertEqual(reopened.entries[a.id]?.plays, 5, "Se guarda")
        reopened.hide(c)
        XCTAssertTrue(ListeningStats(defaults: defaults).unwanted.contains(c.id), "«No me interesa» se guarda")
    }

    func testStatsStaySmall() {
        let stats = ListeningStats(defaults: defaults)
        for i in 0..<(ListeningStats.maxEntries + 30) { stats.played(song(i)) }
        XCTAssertLessThanOrEqual(stats.entries.count, ListeningStats.maxEntries)
    }

    // MARK: - Búsquedas recientes

    func testSearchHistory() {
        let history = SearchHistory(defaults: defaults)
        history.add("Shakira")
        history.add("  rock  ")
        history.add("SHAKIRA")
        XCTAssertEqual(history.searches, ["SHAKIRA", "rock"], "Sin repetidas, la última primero")
        for i in 0..<20 { history.add("búsqueda \(i)") }
        XCTAssertEqual(history.searches.count, SearchHistory.limit)
        XCTAssertEqual(SearchHistory(defaults: defaults).searches.first, "búsqueda 19")
        history.clear()
        XCTAssertTrue(history.searches.isEmpty)
    }

    // MARK: - Listas propias

    func testPlaylists() throws {
        let store = PlaylistStore(defaults: defaults)
        let list = store.create("Para el coche")
        XCTAssertTrue(store.add(song(1), to: list.id))
        XCTAssertFalse(store.add(song(1), to: list.id), "No se repite una canción")
        store.add(song(2), to: list.id)
        store.add(song(3), to: list.id)
        store.add(song(4), to: list.id)
        store.move(from: IndexSet(integer: 0), to: 3, in: list.id)
        XCTAssertEqual(store.list(list.id)?.songs.map(\.id), [song(2).id, song(3).id, song(1).id, song(4).id])
        store.remove(at: IndexSet(integer: 1), from: list.id)
        store.rename(list.id, to: "Viajes")
        let reopened = PlaylistStore(defaults: defaults)
        let saved = try XCTUnwrap(reopened.list(list.id))
        XCTAssertEqual(saved.name, "Viajes")
        XCTAssertEqual(saved.songs.count, 3)
        XCTAssertEqual(store.create("   ").name, "Mi lista 2", "Sin nombre recibe uno")
        reopened.delete(list.id)
        XCTAssertNil(PlaylistStore(defaults: defaults).list(list.id))
    }

    // MARK: - Para ti

    func testSeedsAreVaried() {
        let favorites = [song(1, artist: "A"), song(2, artist: "A"), song(3, artist: "B")]
        let seeds = ForYou.seeds(favorites: favorites, top: [song(4, artist: "C")], recent: [song(5, artist: "D")])
        XCTAssertEqual(Set(seeds.map(\.artist)).count, seeds.count, "Como mucho una canción por artista")
        XCTAssertTrue(seeds.contains { $0.artist == "C" }, "Incluye lo que más escuchas")
        XCTAssertLessThanOrEqual(seeds.count, 4)
        XCTAssertTrue(ForYou.seeds(favorites: [], top: [], recent: []).isEmpty)
    }

    func testBlendTakesTurnsAndSkipsKnownSongs() {
        let r1 = [song(10), song(11), song(12)]
        let r2 = [song(20), song(10), song(21)]
        let mix = ForYou.blend([r1, r2], exclude: [song(11).id])
        XCTAssertEqual(mix.map(\.id), [song(10).id, song(20).id, song(12).id, song(21).id])
        XCTAssertEqual(ForYou.blend([r1, r2], exclude: [], limit: 2).count, 2)
    }

    @MainActor
    func testForYouBuildsSuggestionsFromYourTaste() async {
        let library = YouTubeLibrary(defaults: defaults)
        let stats = ListeningStats(defaults: defaults)
        let liked = song(1, artist: "Shakira")
        library.toggleFavorite(liked)
        library.remember(song(2, artist: "Juanes"))
        stats.hide(song(103))
        let forYou = ForYou(library: library, stats: stats, defaults: defaults)
        forYou.radio = { id in (100..<112).map { self.song($0 + (id == liked.id ? 0 : 50), artist: "Otro") } + [liked] }
        forYou.artistSearch = { _ in [] }
        XCTAssertTrue(forYou.hasTaste)

        await forYou.refresh()
        XCTAssertFalse(forYou.mix.isEmpty, "Sin sugerencias")
        XCTAssertFalse(forYou.mix.contains { $0.id == liked.id }, "No sugiere lo que ya te gusta")
        XCTAssertFalse(forYou.mix.contains { $0.id == self.song(103).id }, "Respeta «No me interesa»")
        XCTAssertTrue(forYou.shelves.contains { $0.title.contains(liked.title) }, "Estantería «Porque te gusta…»")

        forYou.hide(forYou.mix[0])
        let hidden = stats.hidden
        XCTAssertFalse(forYou.mix.contains { hidden.contains($0.id) })

        let reopened = ForYou(library: library, stats: stats, defaults: defaults)
        XCTAssertFalse(reopened.mix.isEmpty, "Las sugerencias se guardan para abrir al momento")
    }

    // MARK: - Voz

    func testSpokenRequestsBecomeSearches() {
        XCTAssertEqual(VoiceSearch.cleanQuery("Pon Despacito de Luis Fonsi, por favor"), "Despacito de Luis Fonsi")
        XCTAssertEqual(VoiceSearch.cleanQuery("quiero escuchar música de Shakira"), "Shakira")
        XCTAssertEqual(VoiceSearch.cleanQuery("Reproduce rock clásico en Prisma"), "rock clásico")
        XCTAssertEqual(VoiceSearch.cleanQuery("Ponte bonita"), "Ponte bonita", "No corta palabras que empiezan igual")
        XCTAssertEqual(VoiceSearch.cleanQuery("pon"), "")
        XCTAssertEqual(VoiceSearch.cleanQuery("  Bad Bunny  "), "Bad Bunny")
    }

    // MARK: - CarPlay

    func testCarPlayHasSearchLibraryAndLike() throws {
        let carPlay = CarPlaySceneDelegate()
        let search = carPlay.searchSections()
        XCTAssertEqual(search.first?.items.first?.text, "Buscar con la voz")
        XCTAssertTrue(search.contains { $0.header == "Explorar" }, "Estilos para buscar de un toque")
        let library = carPlay.librarySections()
        XCTAssertEqual((library.first?.items.first as? CPListItem)?.text, "Me gusta")

        let s = song(77, artist: "Prueba")
        YouTubePlayer.shared.play([s], startAt: 0, radio: false)
        defer {
            if YouTubeLibrary.shared.isFavorite(s) { YouTubeLibrary.shared.toggleFavorite(s) }
            YouTubePlayer.shared.pause()
        }
        let before = CarPlaySceneDelegate.currentIsLiked
        CarPlaySceneDelegate.toggleCurrentLike()
        XCTAssertNotEqual(CarPlaySceneDelegate.currentIsLiked, before, "El corazón de «Ahora suena» cambia Me gusta")
        XCTAssertTrue(YouTubeLibrary.shared.isFavorite(s))
    }
}

/// Para ti con la radio real de YouTube Music (necesita internet).
final class ForYouLiveTests: XCTestCase {
    @MainActor
    func testRealSuggestions() async throws {
        let suite = "ForYouLiveTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = YouTubeLibrary(defaults: defaults)
        library.toggleFavorite(YouTubeSong(id: "kJQP7kiw5Fk", title: "Despacito", artist: "Luis Fonsi", album: "",
                                           duration: 282, thumbnail: ""))
        let forYou = ForYou(library: library, stats: ListeningStats(defaults: defaults), defaults: defaults)
        await forYou.refresh()
        print("[T] Para ti: \(forYou.mix.count) canciones, p. ej. \(forYou.mix.prefix(3).map { "\($0.title) — \($0.artist)" })")
        XCTAssertGreaterThanOrEqual(forYou.mix.count, 10, "YouTube Music no dio sugerencias")
        XCTAssertFalse(forYou.mix.contains { $0.id == "kJQP7kiw5Fk" })
    }
}
