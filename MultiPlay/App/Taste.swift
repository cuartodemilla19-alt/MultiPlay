import Foundation

// Gustos del usuario: «Me gusta» de tu música, lo más escuchado, búsquedas recientes, listas propias
// y las sugerencias «Para ti». Todo se guarda en el iPhone.

/// «Me gusta» de las canciones guardadas (las de YouTube son las favoritas de YouTubeLibrary).
final class LocalLikes: ObservableObject {
    static let shared = LocalLikes()
    @Published private(set) var ids: Set<String>
    private let defaults: UserDefaults
    private let key = "local.likes.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ids = Set(defaults.stringArray(forKey: key) ?? [])
    }

    func isLiked(_ song: Song?) -> Bool { song.map { ids.contains($0.id) } ?? false }

    func toggle(_ song: Song) {
        if ids.contains(song.id) { ids.remove(song.id) } else { ids.insert(song.id) }
        defaults.set(Array(ids), forKey: key)
    }
}

/// Cuánto escuchas cada canción de YouTube y cuáles saltas: alimenta «Lo que más escuchas» y «Para ti».
final class ListeningStats: ObservableObject {
    static let shared = ListeningStats()

    struct Entry: Codable, Equatable {
        var song: YouTubeSong
        var plays: Int
        var skips: Int
        var last: Date
    }

    @Published private(set) var entries: [String: Entry] = [:]
    /// Canciones marcadas «No me interesa» en Para ti.
    @Published private(set) var hidden: Set<String> = []

    private let defaults: UserDefaults
    private let key = "stats.v1"
    private let hiddenKey = "stats.hidden.v1"
    static let maxEntries = 500

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = saved
        }
        hidden = Set(defaults.stringArray(forKey: hiddenKey) ?? [])
    }

    func played(_ song: YouTubeSong, at date: Date = Date()) {
        var entry = entries[song.id] ?? Entry(song: song, plays: 0, skips: 0, last: date)
        entry.song = song
        entry.plays += 1
        entry.last = date
        entries[song.id] = entry
        trim()
        save()
    }

    /// La saltaste a los pocos segundos.
    func skipped(_ song: YouTubeSong) {
        guard var entry = entries[song.id] else { return }
        entry.skips += 1
        entries[song.id] = entry
        save()
    }

    func hide(_ song: YouTubeSong) {
        hidden.insert(song.id)
        defaults.set(Array(hidden), forKey: hiddenKey)
    }

    /// Las que más escuchas (al menos dos veces, descontando las que saltas).
    var topSongs: [YouTubeSong] {
        entries.values
            .filter { $0.plays >= 2 && $0.plays > $0.skips * 2 }
            .sorted { ($0.plays - $0.skips, $0.last) > ($1.plays - $1.skips, $1.last) }
            .prefix(20)
            .map(\.song)
    }

    struct ArtistCount: Hashable {
        let name: String
        let plays: Int
    }

    /// Artistas que más escuchas, con cuántas veces.
    var topArtists: [ArtistCount] {
        var counts: [String: Int] = [:]
        for entry in entries.values where !entry.song.artist.isEmpty {
            counts[entry.song.artist, default: 0] += entry.plays - entry.skips
        }
        return counts.filter { $0.value >= 2 }
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .prefix(10)
            .map { ArtistCount(name: $0.key, plays: $0.value) }
    }

    /// Lo que no quieres que te sugiera: «No me interesa» o canciones que sueles saltar.
    var unwanted: Set<String> {
        hidden.union(entries.values.filter { $0.skips >= 2 && $0.skips * 2 >= $0.plays }.map(\.song.id))
    }

    var totalPlays: Int { entries.values.reduce(0) { $0 + $1.plays } }

    func clear() {
        entries = [:]
        hidden = []
        save()
        defaults.set([String](), forKey: hiddenKey)
    }

    private func trim() {
        guard entries.count > Self.maxEntries else { return }
        let keep = entries.values.sorted { ($0.plays, $0.last) > ($1.plays, $1.last) }.prefix(Self.maxEntries)
        entries = Dictionary(keep.map { ($0.song.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: key) }
    }
}

/// Búsquedas recientes (para repetirlas de un toque, también en el coche).
final class SearchHistory: ObservableObject {
    static let shared = SearchHistory()
    @Published private(set) var searches: [String]
    private let defaults: UserDefaults
    private let key = "search.history.v1"
    static let limit = 12

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        searches = defaults.stringArray(forKey: key) ?? []
    }

    func add(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        var list = searches.filter { $0.compare(q, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame }
        list.insert(q, at: 0)
        searches = Array(list.prefix(Self.limit))
        defaults.set(searches, forKey: key)
    }

    func remove(_ query: String) {
        searches.removeAll { $0 == query }
        defaults.set(searches, forKey: key)
    }

    func clear() {
        searches = []
        defaults.set(searches, forKey: key)
    }
}

/// Listas propias de canciones de YouTube.
struct Playlist: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var songs: [YouTubeSong]
    var updated: Date
}

final class PlaylistStore: ObservableObject {
    static let shared = PlaylistStore()
    @Published private(set) var lists: [Playlist] = []
    private let defaults: UserDefaults
    private let key = "playlists.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode([Playlist].self, from: data) {
            lists = saved
        }
    }

    func list(_ id: UUID) -> Playlist? { lists.first { $0.id == id } }

    @discardableResult
    func create(_ name: String, with songs: [YouTubeSong] = []) -> Playlist {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = Playlist(id: UUID(), name: clean.isEmpty ? "Mi lista \(lists.count + 1)" : clean,
                            songs: songs, updated: Date())
        lists.insert(list, at: 0)
        save()
        return list
    }

    func rename(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        update(id) { $0.name = clean }
    }

    func delete(_ id: UUID) {
        lists.removeAll { $0.id == id }
        save()
    }

    /// Añade al final. false si ya estaba.
    @discardableResult
    func add(_ song: YouTubeSong, to id: UUID) -> Bool {
        guard let list = list(id), !list.songs.contains(where: { $0.id == song.id }) else { return false }
        update(id) { $0.songs.append(song) }
        return true
    }

    func remove(at offsets: IndexSet, from id: UUID) {
        update(id) { list in
            for i in offsets.sorted(by: >) where list.songs.indices.contains(i) { list.songs.remove(at: i) }
        }
    }

    func move(from source: IndexSet, to destination: Int, in id: UUID) {
        update(id) { list in
            let moving = source.sorted().filter { list.songs.indices.contains($0) }.map { list.songs[$0] }
            for i in source.sorted(by: >) where list.songs.indices.contains(i) { list.songs.remove(at: i) }
            let before = source.filter { $0 < destination }.count
            let at = min(max(destination - before, 0), list.songs.count)
            list.songs.insert(contentsOf: moving, at: at)
        }
    }

    private func update(_ id: UUID, _ change: (inout Playlist) -> Void) {
        guard let i = lists.firstIndex(where: { $0.id == id }) else { return }
        change(&lists[i])
        lists[i].updated = Date()
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(lists) { defaults.set(data, forKey: key) }
    }
}

/// «Para ti»: canciones nuevas según tus gustos. Parte de tus favoritas, de lo que más escuchas y de lo
/// último que pusiste; para cada una pide a YouTube Music su radio (canciones parecidas) y lo mezcla,
/// quitando lo que ya conoces, lo que saltas y lo marcado «No me interesa».
final class ForYou: ObservableObject {
    static let shared = ForYou(library: .shared, stats: .shared)

    struct Shelf: Codable, Identifiable, Equatable {
        var id: String { title }
        let title: String
        let songs: [YouTubeSong]
    }

    private struct Saved: Codable {
        let mix: [YouTubeSong]
        let shelves: [Shelf]
        let updated: Date
    }

    @Published private(set) var mix: [YouTubeSong] = []
    @Published private(set) var shelves: [Shelf] = []
    @Published private(set) var updated: Date?
    @Published private(set) var isLoading = false

    private let library: YouTubeLibrary
    private let stats: ListeningStats
    private let defaults: UserDefaults
    private let key = "foryou.v1"
    /// Se puede cambiar en las pruebas.
    var radio: (String) async throws -> [YouTubeSong] = { try await YouTubeSearch.radio(for: $0) }
    var artistSearch: (String) async throws -> [YouTubeSong] = { try await YouTubeSearch.search($0) }
    static let staleAfter: TimeInterval = 4 * 3600

    init(library: YouTubeLibrary, stats: ListeningStats, defaults: UserDefaults = .standard) {
        self.library = library
        self.stats = stats
        self.defaults = defaults
        if let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            mix = saved.mix
            shelves = saved.shelves
            updated = saved.updated
        }
    }

    /// ¿Hay de dónde sacar tus gustos?
    var hasTaste: Bool { !library.favorites.isEmpty || !library.recent.isEmpty || !stats.topSongs.isEmpty }

    func refreshIfStale() {
        guard hasTaste, !isLoading else { return }
        if mix.isEmpty || Date().timeIntervalSince(updated ?? .distantPast) > Self.staleAfter {
            Task { await refresh() }
        }
    }

    /// Canciones de partida: variadas (como mucho una por artista).
    static func seeds(favorites: [YouTubeSong], top: [YouTubeSong], recent: [YouTubeSong], limit: Int = 4) -> [YouTubeSong] {
        var picked: [YouTubeSong] = []
        var artists = Set<String>()
        func take(_ songs: [YouTubeSong], _ count: Int) {
            var taken = 0
            for song in songs where taken < count && picked.count < limit {
                let artist = song.artist.lowercased()
                guard !picked.contains(where: { $0.id == song.id }), artist.isEmpty || !artists.contains(artist) else { continue }
                picked.append(song)
                if !artist.isEmpty { artists.insert(artist) }
                taken += 1
            }
        }
        take(Array(favorites.prefix(10)).shuffled(), 2)
        take(Array(top.prefix(8)).shuffled(), 2)
        take(Array(recent.prefix(6)), limit)
        take(favorites, limit)
        return picked
    }

    /// Mezcla las radios por turnos, sin repetir ni incluir lo excluido.
    static func blend(_ radios: [[YouTubeSong]], exclude: Set<String>, limit: Int = 40) -> [YouTubeSong] {
        var seen = exclude
        var result: [YouTubeSong] = []
        var cursors = Array(repeating: 0, count: radios.count)
        var progressed = true
        while result.count < limit && progressed {
            progressed = false
            for (i, list) in radios.enumerated() where result.count < limit {
                while cursors[i] < list.count {
                    let song = list[cursors[i]]
                    cursors[i] += 1
                    if seen.insert(song.id).inserted {
                        result.append(song)
                        progressed = true
                        break
                    }
                }
            }
        }
        return result
    }

    @MainActor
    func refresh() async {
        guard !isLoading else { return }
        let seeds = Self.seeds(favorites: library.favorites, top: stats.topSongs, recent: library.recent)
        guard !seeds.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        let known = Set(library.favorites.map(\.id)).union(library.recent.prefix(25).map(\.id))
            .union(seeds.map(\.id)).union(stats.unwanted)

        let fetch = radio
        var radios: [[YouTubeSong]] = Array(repeating: [], count: seeds.count)
        await withTaskGroup(of: (Int, [YouTubeSong]).self) { group in
            for (i, seed) in seeds.enumerated() {
                group.addTask { (i, (try? await fetch(seed.id)) ?? []) }
            }
            for await (i, songs) in group { radios[i] = songs }
        }
        let newMix = Self.blend(radios, exclude: known)
        guard !newMix.isEmpty else {
            Log.add("Para ti: YouTube no dio sugerencias")
            return
        }
        var newShelves: [Shelf] = []
        for (i, seed) in seeds.enumerated() {
            let songs = Self.blend([radios[i]], exclude: known, limit: 15)
            if songs.count >= 4 { newShelves.append(Shelf(title: "Porque te gusta «\(seed.title)»", songs: songs)) }
        }
        if let artist = stats.topArtists.first?.name ?? library.favorites.first?.artist, !artist.isEmpty,
           let found = try? await artistSearch(artist) {
            let more = found.filter { $0.artist.localizedCaseInsensitiveContains(artist) && !stats.unwanted.contains($0.id) }
            if more.count >= 4 { newShelves.append(Shelf(title: "Más de \(artist)", songs: Array(more.prefix(15)))) }
        }
        mix = newMix
        shelves = newShelves
        updated = Date()
        if let data = try? JSONEncoder().encode(Saved(mix: mix, shelves: shelves, updated: Date())) {
            defaults.set(data, forKey: key)
        }
        Log.add("Para ti: \(newMix.count) sugerencias de \(seeds.count) canciones que te gustan")
    }

    /// «No me interesa»: fuera de Para ti ahora y en adelante.
    func hide(_ song: YouTubeSong) {
        stats.hide(song)
        mix.removeAll { $0.id == song.id }
        shelves = shelves.map { Shelf(title: $0.title, songs: $0.songs.filter { $0.id != song.id }) }
    }
}
