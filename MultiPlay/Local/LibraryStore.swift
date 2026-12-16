import Foundation
import MediaPlayer

/// Dos fuentes locales:
/// - Música del iPhone: la biblioteca de la app Música (sincronizada, comprada o de Apple Music).
/// - Importadas: archivos copiados a la app con "+" (Archivos, iCloud Drive, USB) o desde el Finder/iTunes.
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var tracks: [Track] = []        // importadas
    @Published private(set) var deviceTracks: [Track] = []  // app Música
    @Published private(set) var isLoading = false
    @Published private(set) var deviceAccess: MPMediaLibraryAuthorizationStatus = MPMediaLibrary.authorizationStatus()

    var allTracks: [Track] { deviceTracks + tracks }

    /// Acceso rápido a los MPMediaItem por persistentID (solo desde el hilo principal).
    private(set) var itemsByID: [UInt64: MPMediaItem] = [:]

    static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "alac", "mp4"]

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var musicDirectory: URL {
        let url = documents.appendingPathComponent("Music", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    private init() {
        NotificationCenter.default.addObserver(forName: .MPMediaLibraryDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.loadDeviceLibrary()
        }
    }

    func reload() {
        reloadImported()
        loadDeviceLibrary()
    }

    // MARK: - App Música

    func requestDeviceAccess() {
        MPMediaLibrary.requestAuthorization { _ in
            DispatchQueue.main.async { self.loadDeviceLibrary() }
        }
    }

    func loadDeviceLibrary() {
        deviceAccess = MPMediaLibrary.authorizationStatus()
        guard deviceAccess == .authorized else {
            deviceTracks = []
            return
        }
        MPMediaLibrary.default().beginGeneratingLibraryChangeNotifications()
        DispatchQueue.global(qos: .userInitiated).async {
            let items = MPMediaQuery.songs().items ?? []
            var map: [UInt64: MPMediaItem] = [:]
            for item in items { map[item.persistentID] = item }
            let list = items.map(Track.init(item:))
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            DispatchQueue.main.async {
                self.itemsByID = map
                self.deviceTracks = list
            }
        }
    }

    // MARK: - Importadas

    private func reloadImported() {
        let fm = FileManager.default

        // Archivos copiados con el Finder aterrizan en Documents: se mueven a Music.
        if let loose = try? fm.contentsOfDirectory(at: Self.documents, includingPropertiesForKeys: nil) {
            for file in loose where Self.isAudio(file.lastPathComponent) {
                try? fm.moveItem(at: file, to: uniqueDestination(for: file.lastPathComponent))
            }
        }

        let names = ((try? fm.contentsOfDirectory(atPath: Self.musicDirectory.path)) ?? [])
            .filter(Self.isAudio)

        isLoading = true
        Task {
            var result: [Track] = []
            for name in names { result.append(await Track.load(fileName: name)) }
            result.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            let loaded = result
            await MainActor.run {
                self.tracks = loaded
                self.isLoading = false
            }
        }
    }

    func importFiles(_ urls: [URL]) {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                try FileManager.default.copyItem(at: url, to: uniqueDestination(for: url.lastPathComponent))
            } catch {
                print("No se pudo importar \(url.lastPathComponent):", error)
            }
        }
        reloadImported()
    }

    /// Solo borra canciones importadas (las de la app Música se gestionan desde Música).
    func delete(_ track: Track) {
        guard track.isImported, let url = track.playableURL else { return }
        try? FileManager.default.removeItem(at: url)
        tracks.removeAll { $0 == track }
    }

    private static func isAudio(_ name: String) -> Bool {
        audioExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    private func uniqueDestination(for name: String) -> URL {
        let dir = Self.musicDirectory
        var candidate = dir.appendingPathComponent(name)
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base) (\(n)).\(ext)")
            n += 1
        }
        return candidate
    }
}
