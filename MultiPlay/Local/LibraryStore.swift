import Foundation

/// Música guardada en la memoria del iPhone (carpeta Documents/Music de la app).
/// Se puede llenar con el botón "+" (app Archivos, iCloud Drive, USB…)
/// o copiando archivos desde el Finder / iTunes en el Mac o PC.
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var tracks: [Track] = []
    @Published private(set) var isLoading = false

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

    private init() {}

    func reload() {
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
            await MainActor.run {
                self.tracks = result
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
        reload()
    }

    func delete(_ track: Track) {
        try? FileManager.default.removeItem(at: track.url)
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
