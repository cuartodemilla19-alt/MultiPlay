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
    /// Álbum (vacío si el archivo no lo dice) y número de pista dentro del álbum (0 = desconocido).
    var album: String = ""
    var track: Int = 0
    /// Artista del álbum (recopilatorios); vacío = el de la canción.
    var albumArtist: String = ""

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
        Task.detached(priority: .userInitiated) {
            let start = CFAbsoluteTimeGetCurrent()
            let files = await Self.scanFiles()
            let access = MPMediaLibrary.authorizationStatus()
            let device = access == .authorized ? Self.scanDevice() : []
            Log.add(String(format: "Biblioteca: %d archivos, %d del iPhone (%.2f s)", files.count, device.count, CFAbsoluteTimeGetCurrent() - start))
            await MainActor.run {
                self.imported = files
                self.device = device
                self.deviceAccess = access
                self.isLoading = false
                completion?()
            }
        }
    }

    /// Archivos de audio en Documentos (incluidas subcarpetas), con su ruta relativa.
    private static func audioFiles() -> [(url: URL, relative: String)] {
        let root = documents.resolvingSymlinksInPath()
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                           options: [.skipsHiddenFiles]) else { return [] }
        var found: [(url: URL, relative: String)] = []
        while let url = walker.nextObject() as? URL {
            guard isAudio(url) else { continue }
            let full = url.resolvingSymlinksInPath().path
            let relative = full.hasPrefix(root.path) ? String(full.dropFirst(root.path.count + 1)) : url.lastPathComponent
            found.append((url, relative))
        }
        return found
    }

    private static func scanFiles() async -> [Song] {
        var songs: [Song] = []
        for file in audioFiles() {
            songs.append(await song(file: file.url, relative: file.relative))
        }
        return songs.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Lee título, artista y duración sin bloquear (las lecturas síncronas de AVFoundation pueden atascarse).
    static func song(file url: URL, relative: String) async -> Song {
        let asset = AVURLAsset(url: url)
        var title = url.deletingPathExtension().lastPathComponent
        var artist = "Archivo"
        var album = ""
        var track = 0
        var seconds = 0.0
        if let loaded = try? await asset.load(.commonMetadata, .duration) {
            let (metadata, duration) = loaded
            for item in metadata {
                guard let key = item.commonKey, key == .commonKeyTitle || key == .commonKeyArtist || key == .commonKeyAlbumName,
                      let value = try? await item.load(.stringValue), !value.isEmpty else { continue }
                switch key {
                case .commonKeyTitle: title = value
                case .commonKeyArtist: artist = value
                default: album = value
                }
            }
            let s = CMTimeGetSeconds(duration)
            if s.isFinite { seconds = s }
        }
        if let all = try? await asset.load(.metadata) {
            track = await trackNumber(in: all)
        }
        // Sin etiqueta de álbum: si está en una carpeta propia, esa carpeta hace de álbum.
        if album.isEmpty {
            let folder = (relative as NSString).deletingLastPathComponent
            let name = (folder as NSString).lastPathComponent
            if !name.isEmpty && name != "Música" && name != "Inbox" { album = name }
        }
        return Song(source: .file(relative), title: title, artist: artist, duration: seconds, url: url,
                    album: album, track: track)
    }

    /// Número de pista de las etiquetas ID3 («3/12») o iTunes.
    private static func trackNumber(in metadata: [AVMetadataItem]) async -> Int {
        for item in metadata {
            guard let id = item.identifier,
                  id == .id3MetadataTrackNumber || id == .iTunesMetadataTrackNumber else { continue }
            if let text = try? await item.load(.stringValue),
               let n = Int(text.split(separator: "/").first?.trimmingCharacters(in: .whitespaces) ?? "") {
                return n
            }
            if let number = try? await item.load(.numberValue) { return number.intValue }
            if let data = try? await item.load(.dataValue), data.count >= 4 {
                return Int(data[data.startIndex + 2]) << 8 | Int(data[data.startIndex + 3])   // iTunes: 0,0,n,n,total…
            }
        }
        return 0
    }

    private static func scanDevice() -> [Song] {
        let items = MPMediaQuery.songs().items ?? []
        return items.map {
            Song(source: .library($0.persistentID), title: $0.title ?? "Sin título",
                 artist: $0.artist ?? "Artista desconocido", duration: $0.playbackDuration, url: $0.assetURL,
                 album: $0.albumTitle ?? "", track: $0.albumTrackNumber, albumArtist: $0.albumArtist ?? "")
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
                let destination = Self.uniqueDestination(for: WebGuard.safeFileName(url.lastPathComponent))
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
        // Solo se borra lo que está en la carpeta de música de Prisma.
        guard WebGuard.isInside(url, folder: Self.musicFolder) else {
            Log.add("No se borra un archivo fuera de la carpeta de música")
            return
        }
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

    func cached(_ song: Song?) -> UIImage? {
        guard let song else { return nil }
        return cache.object(forKey: song.id as NSString)
    }

    func image(for song: Song?) async -> UIImage? {
        guard let song else { return nil }
        if let hit = cache.object(forKey: song.id as NSString) { return hit }
        let image: UIImage?
        switch song.source {
        case .file:
            image = await Self.fileArtwork(song.url)
        case .library(let pid):
            image = await withCheckedContinuation { continuation in
                work.async { continuation.resume(returning: Self.libraryArtwork(pid)) }
            }
        }
        if let image { cache.setObject(image, forKey: song.id as NSString) }
        return image
    }

    private static func fileArtwork(_ url: URL?) async -> UIImage? {
        guard let url else { return nil }
        let asset = AVURLAsset(url: url)
        guard let metadata = try? await asset.load(.commonMetadata),
              let item = metadata.first(where: { $0.commonKey == .commonKeyArtwork }),
              let data = try? await item.load(.dataValue) else { return nil }
        return ImageDecoding.decode(data, maxPixels: 700)
    }

    private static func libraryArtwork(_ pid: UInt64) -> UIImage? {
        let query = MPMediaQuery.songs()
        query.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: pid),
                                                          forProperty: MPMediaItemPropertyPersistentID))
        return query.items?.first?.artwork?.image(at: CGSize(width: 600, height: 600))?.preparingForDisplay()
    }
}
