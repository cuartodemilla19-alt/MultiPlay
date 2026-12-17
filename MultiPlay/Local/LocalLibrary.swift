import AVFoundation
import MediaPlayer
import UIKit

/// Una canción guardada: un archivo importado a la app o una canción de la app Música del iPhone.
struct Song: Identifiable, Hashable {
    enum Source: Hashable {
        case file(String)       // ruta dentro de Documentos
        case library(UInt64)    // persistentID de la app Música
    }

    let source: Source
    var title: String
    var artist: String
    var duration: Double
    /// nil = no se puede reproducir (canción de Apple Music protegida o solo en la nube).
    var url: URL?

    var id: String {
        switch source {
        case .file(let path): return "f:" + path
        case .library(let pid): return "l:\(pid)"
        }
    }

    var isImported: Bool {
        if case .file = source { return true }
        return false
    }

    var isPlayable: Bool { url != nil }
}

/// La música guardada: archivos en Documentos (importados o copiados desde el ordenador) y,
/// si se da permiso, la biblioteca de la app Música.
final class LocalLibrary: ObservableObject {
    static let shared = LocalLibrary()

    @Published private(set) var imported: [Song] = []
    @Published private(set) var device: [Song] = []
    @Published private(set) var deviceAccess = MPMediaLibrary.authorizationStatus()
    @Published private(set) var isLoading = false

    var songs: [Song] { imported + device }

    private let work = DispatchQueue(label: "prisma.library", qos: .userInitiated)

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var musicFolder: URL {
        let url = documents.appendingPathComponent("Música", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "alac", "m4b", "mp4"]

    static func isAudio(_ url: URL) -> Bool { audioExtensions.contains(url.pathExtension.lowercased()) }

    // MARK: - Cargar

    func reload(completion: (() -> Void)? = nil) {
        isLoading = true
        work.async {
            let start = CFAbsoluteTimeGetCurrent()
            let files = Self.scanFiles()
            let access = MPMediaLibrary.authorizationStatus()
            let device = access == .authorized ? Self.scanDevice() : []
            Log.add(String(format: "Biblioteca: %d archivos, %d del iPhone (%.2f s)", files.count, device.count, CFAbsoluteTimeGetCurrent() - start))
            DispatchQueue.main.async {
                self.imported = files
                self.device = device
                self.deviceAccess = access
                self.isLoading = false
                completion?()
            }
        }
    }

    private static func scanFiles() -> [Song] {
        let root = documents.resolvingSymlinksInPath()
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                           options: [.skipsHiddenFiles]) else { return [] }
        var songs: [Song] = []
        for case let url as URL in walker where isAudio(url) {
            let full = url.resolvingSymlinksInPath().path
            let relative = full.hasPrefix(root.path) ? String(full.dropFirst(root.path.count + 1)) : url.lastPathComponent
            songs.append(song(file: url, relative: relative))
        }
        return songs.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    static func song(file url: URL, relative: String) -> Song {
        let asset = AVURLAsset(url: url)
        var title = url.deletingPathExtension().lastPathComponent
        var artist = "Archivo"
        for item in asset.commonMetadata {
            if item.commonKey == .commonKeyTitle, let value = item.stringValue, !value.isEmpty { title = value }
            if item.commonKey == .commonKeyArtist, let value = item.stringValue, !value.isEmpty { artist = value }
        }
        let seconds = CMTimeGetSeconds(asset.duration)
        return Song(source: .file(relative), title: title, artist: artist,
                    duration: seconds.isFinite ? seconds : 0, url: url)
    }

    private static func scanDevice() -> [Song] {
        let items = MPMediaQuery.songs().items ?? []
        return items.map {
            Song(source: .library($0.persistentID), title: $0.title ?? "Sin título",
                 artist: $0.artist ?? "Artista desconocido", duration: $0.playbackDuration, url: $0.assetURL)
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    // MARK: - Biblioteca del iPhone

    func requestDeviceAccess() {
        MPMediaLibrary.requestAuthorization { [weak self] _ in
            DispatchQueue.main.async { self?.reload() }
        }
    }

    // MARK: - Importar y borrar

    func importFiles(_ urls: [URL], completion: (() -> Void)? = nil) {
        isLoading = true
        work.async {
            var copied = 0
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let destination = Self.uniqueDestination(for: url.lastPathComponent)
                do {
                    try FileManager.default.copyItem(at: url, to: destination)
                    copied += 1
                } catch {
                    Log.add("No se pudo importar \(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            Log.add("Importadas \(copied) canciones")
            DispatchQueue.main.async { self.reload(completion: completion) }
        }
    }

    func delete(_ song: Song, completion: (() -> Void)? = nil) {
        guard song.isImported, let url = song.url else { return }
        try? FileManager.default.removeItem(at: url)
        reload(completion: completion)
    }

    private static func uniqueDestination(for name: String) -> URL {
        let folder = musicFolder
        var candidate = folder.appendingPathComponent(name)
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}

/// Carátulas (de la etiqueta del archivo o de la app Música), con caché.
final class ArtworkLoader {
    static let shared = ArtworkLoader()
    private let cache = NSCache<NSString, UIImage>()
    private let work = DispatchQueue(label: "prisma.artwork", qos: .utility)

    func image(for song: Song?) async -> UIImage? {
        guard let song else { return nil }
        if let hit = cache.object(forKey: song.id as NSString) { return hit }
        return await withCheckedContinuation { continuation in
            work.async {
                let image = Self.load(song)
                if let image { self.cache.setObject(image, forKey: song.id as NSString) }
                continuation.resume(returning: image)
            }
        }
    }

    private static func load(_ song: Song) -> UIImage? {
        switch song.source {
        case .file:
            guard let url = song.url else { return nil }
            let item = AVURLAsset(url: url).commonMetadata.first { $0.commonKey == .commonKeyArtwork }
            return item?.dataValue.flatMap { UIImage(data: $0) }
        case .library(let pid):
            let query = MPMediaQuery.songs()
            query.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: pid),
                                                              forProperty: MPMediaItemPropertyPersistentID))
            return query.items?.first?.artwork?.image(at: CGSize(width: 600, height: 600))
        }
    }
}
