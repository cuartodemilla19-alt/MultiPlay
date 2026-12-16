import UIKit

struct Playlist: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var items: [MediaItem] = []
    var pinned = false
    var created = Date()
    var updated = Date()

    var totalDuration: Double { items.reduce(0) { $0 + $1.duration } }
}

/// Estadísticas de escucha (disponibles siempre, sin esperar a fin de año).
struct PlayStats: Codable {
    var plays: [String: Int] = [:]
    var known: [String: MediaItem] = [:]
    var artistSeconds: [String: Double] = [:]
    var daySeconds: [String: Double] = [:]
    var totalSeconds: Double = 0
}

/// Lo que el usuario guarda: playlists, Me gusta, historial, canciones ocultas y estadísticas.
/// Se guarda en un archivo JSON dentro de la app.
final class UserLibrary: ObservableObject {
    static let shared = UserLibrary()

    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var liked: [MediaItem] = []
    @Published private(set) var recent: [MediaItem] = []
    @Published private(set) var hidden: [MediaItem] = []
    /// No es @Published: cambia cada medio segundo mientras suena (las vistas lo leen al abrirse).
    private(set) var stats = PlayStats()
    private var statsDirty = false

    private struct Snapshot: Codable {
        var playlists: [Playlist]
        var liked: [MediaItem]
        var recent: [MediaItem]
        var hidden: [MediaItem]
        var stats: PlayStats
    }

    private var hiddenIDs = Set<String>()
    private var likedIDs = Set<String>()
    private var saveWork: DispatchWorkItem?

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }

    private init() {
        if let data = try? Data(contentsOf: Self.fileURL),
           let snap = try? JSONDecoder().decode(Snapshot.self, from: data) {
            playlists = snap.playlists
            liked = snap.liked
            recent = snap.recent
            hidden = snap.hidden
            stats = snap.stats
        } else {
            migrateOldYouTubeLists()
        }
        rebuildIndexes()
    }

    /// Versiones anteriores guardaban Me gusta y recientes de YouTube aparte.
    private func migrateOldYouTubeLists() {
        func load(_ key: String) -> [MediaItem] {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let songs = try? JSONDecoder().decode([YouTubeSong].self, from: data) else { return [] }
            return MediaItem.list(songs)
        }
        liked = load("ytLiked")
        recent = load("ytRecent")
        if !liked.isEmpty || !recent.isEmpty { scheduleSave() }
    }

    private func rebuildIndexes() {
        hiddenIDs = Set(hidden.map(\.id))
        likedIDs = Set(liked.map(\.id))
    }

    // MARK: - Me gusta

    func isLiked(_ item: MediaItem) -> Bool { likedIDs.contains(item.id) }

    func toggleLike(_ item: MediaItem) {
        if let i = liked.firstIndex(where: { $0.id == item.id }) {
            liked.remove(at: i)
        } else {
            liked.insert(item, at: 0)
        }
        rebuildIndexes()
        scheduleSave()
        AudioRouter.shared.refreshFeedback()
    }

    // MARK: - Historial

    func addRecent(_ item: MediaItem) {
        recent.removeAll { $0.id == item.id }
        recent.insert(item, at: 0)
        if recent.count > 60 { recent.removeLast(recent.count - 60) }
        scheduleSave()
    }

    func removeRecent(_ item: MediaItem) {
        recent.removeAll { $0.id == item.id }
        scheduleSave()
    }

    func clearRecent() {
        recent = []
        scheduleSave()
    }

    // MARK: - Canciones ocultas (se saltan en listas, aleatorio y radio)

    func isHidden(_ item: MediaItem) -> Bool { hiddenIDs.contains(item.id) }

    func hide(_ item: MediaItem) {
        guard !isHidden(item) else { return }
        hidden.insert(item, at: 0)
        rebuildIndexes()
        scheduleSave()
    }

    func unhide(_ item: MediaItem) {
        hidden.removeAll { $0.id == item.id }
        rebuildIndexes()
        scheduleSave()
    }

    // MARK: - Playlists

    func playlist(_ id: UUID) -> Playlist? { playlists.first { $0.id == id } }

    @discardableResult
    func createPlaylist(named name: String, with items: [MediaItem] = []) -> Playlist {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = Playlist(name: clean.isEmpty ? "Mi playlist n.º \(playlists.count + 1)" : clean, items: items)
        playlists.insert(list, at: 0)
        scheduleSave()
        return list
    }

    func rename(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        mutate(id) { $0.name = clean }
    }

    func deletePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        scheduleSave()
    }

    func togglePin(_ id: UUID) { mutate(id) { $0.pinned.toggle() } }

    /// Añade sin duplicar; devuelve cuántas se añadieron.
    @discardableResult
    func add(_ items: [MediaItem], to id: UUID) -> Int {
        var added = 0
        mutate(id) { list in
            let existing = Set(list.items.map(\.id))
            for item in items where !existing.contains(item.id) {
                list.items.append(item)
                added += 1
            }
        }
        return added
    }

    func contains(_ item: MediaItem, in id: UUID) -> Bool {
        playlist(id)?.items.contains { $0.id == item.id } ?? false
    }

    func remove(_ item: MediaItem, from id: UUID) {
        mutate(id) { $0.items.removeAll { $0.id == item.id } }
    }

    func removeItems(at offsets: IndexSet, from id: UUID) {
        mutate(id) { $0.items.remove(atOffsets: offsets) }
    }

    func moveItems(from source: IndexSet, to destination: Int, in id: UUID) {
        mutate(id) { $0.items.move(fromOffsets: source, toOffset: destination) }
    }

    private func mutate(_ id: UUID, _ change: (inout Playlist) -> Void) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        change(&playlists[i])
        playlists[i].updated = Date()
        scheduleSave()
    }

    // MARK: - Estadísticas

    func countPlay(_ item: MediaItem) {
        stats.plays[item.id, default: 0] += 1
        topCache = nil
        stats.known[item.id] = item
        statsDirty = true
    }

    func addListening(_ seconds: Double, for item: MediaItem) {
        stats.totalSeconds += seconds
        stats.daySeconds[Self.dayKey(Date()), default: 0] += seconds
        if !item.artist.isEmpty && !item.isLive {
            stats.artistSeconds[item.artist, default: 0] += seconds
        }
        statsDirty = true
    }

    /// Lo llama el reproductor cada cierto tiempo y al pasar a segundo plano.
    func saveStatsIfNeeded() {
        guard statsDirty else { return }
        statsDirty = false
        saveNow()
    }

    func clearStats() {
        objectWillChange.send()
        stats = PlayStats()
        topCache = nil
        saveNow()
    }

    static func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Se calcula una vez y se guarda hasta la siguiente reproducción contada
    /// (Inicio, Biblioteca y CarPlay lo consultan muchas veces).
    private var topCache: [(item: MediaItem, plays: Int)]?

    var topItems: [(item: MediaItem, plays: Int)] {
        if let topCache { return topCache }
        var result: [(item: MediaItem, plays: Int)] = []
        for entry in stats.plays.sorted(by: { $0.value > $1.value }) {
            if let item = stats.known[entry.key] { result.append((item: item, plays: entry.value)) }
        }
        topCache = result
        return result
    }

    /// Todo lo escuchado en YouTube (en el reproductor o en la pestaña YouTube):
    /// primero lo más reciente y después lo más escuchado.
    func youtubeHistory(limit: Int = 100) -> [MediaItem] {
        var seen = Set<String>()
        var result: [MediaItem] = []
        let candidates = recent.filter { $0.kind == .youtube }
            + topItems.map(\.item).filter { $0.kind == .youtube }
        for item in candidates where !isHidden(item) && seen.insert(item.id).inserted {
            result.append(item)
            if result.count >= limit { break }
        }
        return result
    }

    var topArtists: [(name: String, seconds: Double)] {
        stats.artistSeconds.sorted(by: { $0.value > $1.value })
            .map { entry -> (name: String, seconds: Double) in (name: entry.key, seconds: entry.value) }
    }

    func seconds(lastDays n: Int) -> Double {
        (0..<n).reduce(0) { $0 + seconds(onDayBack: $1) }
    }

    /// Segundos escuchados hace `back` días (0 = hoy).
    func seconds(onDayBack back: Int) -> Double {
        let day = Calendar.current.date(byAdding: .day, value: -back, to: Date()) ?? Date()
        return stats.daySeconds[Self.dayKey(day)] ?? 0
    }

    // MARK: - Guardado

    func scheduleSave(delay: Double = 0.6) {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Escritura en disco fuera del hilo principal (la interfaz no se para mientras se guarda).
    private static let ioQueue = DispatchQueue(label: "multiplay.library.save", qos: .utility)

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        statsDirty = false
        let snap = Snapshot(playlists: playlists, liked: liked, recent: recent, hidden: hidden, stats: stats)
        let url = Self.fileURL
        // Unos segundos de margen por si la app pasa a segundo plano mientras escribe.
        let task = UIApplication.shared.beginBackgroundTask(withName: "SaveLibrary")
        Self.ioQueue.async {
            if let data = try? JSONEncoder().encode(snap) { try? data.write(to: url, options: .atomic) }
            DispatchQueue.main.async {
                if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
            }
        }
    }
}
