import AVFoundation
import MediaPlayer
import UIKit

struct Track: Identifiable, Hashable {
    enum Origin: Hashable {
        case file(String)      // importada a la app (Documents/Music)
        case library(UInt64)   // biblioteca de la app Música (persistentID)
    }

    let origin: Origin
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var trackNumber: Int
    /// Solo para canciones de la app Música: nil si está protegida (Apple Music) o en la nube.
    var assetURL: URL?

    var id: String {
        switch origin {
        case .file(let name): return "file:" + name
        case .library(let pid): return "lib:\(pid)"
        }
    }

    var isImported: Bool {
        if case .file = origin { return true }
        return false
    }

    /// URL reproducible con AVPlayer; nil para canciones protegidas (se reproducen con el reproductor del sistema).
    var playableURL: URL? {
        switch origin {
        case .file(let name): return LibraryStore.musicDirectory.appendingPathComponent(name)
        case .library: return assetURL
        }
    }

    var isProtected: Bool { !isImported && assetURL == nil }

    var mediaItem: MPMediaItem? {
        guard case .library(let pid) = origin else { return nil }
        if let item = LibraryStore.shared.itemsByID[pid] { return item }
        let query = MPMediaQuery.songs()
        query.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: pid),
                                                          forProperty: MPMediaItemPropertyPersistentID))
        return query.items?.first
    }

    init(item: MPMediaItem) {
        origin = .library(item.persistentID)
        title = item.title ?? "Sin título"
        artist = item.artist ?? "Artista desconocido"
        album = item.albumTitle ?? ""
        duration = item.playbackDuration
        trackNumber = item.albumTrackNumber
        assetURL = item.assetURL
    }

    private init(fileName: String) {
        origin = .file(fileName)
        title = (fileName as NSString).deletingPathExtension
        artist = "Artista desconocido"
        album = ""
        duration = 0
        trackNumber = 0
        assetURL = nil
    }

    /// Lee título, artista, álbum y duración de las etiquetas del archivo importado.
    static func load(fileName: String) async -> Track {
        var track = Track(fileName: fileName)
        let asset = AVURLAsset(url: LibraryStore.musicDirectory.appendingPathComponent(fileName))
        if let loaded = try? await asset.load(.commonMetadata, .duration) {
            let (meta, dur) = loaded
            track.duration = dur.seconds.isFinite ? dur.seconds : 0
            if let v = await string(meta, .commonIdentifierTitle), !v.isEmpty { track.title = v }
            if let v = await string(meta, .commonIdentifierArtist), !v.isEmpty { track.artist = v }
            if let v = await string(meta, .commonIdentifierAlbumName), !v.isEmpty { track.album = v }
        }
        return track
    }

    func loadArtwork() async -> UIImage? {
        switch origin {
        case .library:
            return await MainActor.run { mediaItem?.artwork?.image(at: CGSize(width: 600, height: 600)) }
        case .file:
            guard let url = playableURL else { return nil }
            let asset = AVURLAsset(url: url)
            guard let meta = try? await asset.load(.commonMetadata),
                  let item = AVMetadataItem.metadataItems(from: meta, filteredByIdentifier: .commonIdentifierArtwork).first,
                  let data = try? await item.load(.dataValue) else { return nil }
            return UIImage(data: data)
        }
    }

    private static func string(_ items: [AVMetadataItem], _ id: AVMetadataIdentifier) async -> String? {
        guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id).first else { return nil }
        return try? await item.load(.stringValue)
    }
}
