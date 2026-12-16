import AVFoundation
import UIKit

struct Track: Identifiable, Hashable {
    let fileName: String
    var title: String
    var artist: String
    var album: String
    var duration: Double

    var id: String { fileName }
    var url: URL { LibraryStore.musicDirectory.appendingPathComponent(fileName) }

    /// Lee título, artista, álbum y duración de las etiquetas del archivo.
    static func load(fileName: String) async -> Track {
        let url = LibraryStore.musicDirectory.appendingPathComponent(fileName)
        var track = Track(fileName: fileName,
                          title: url.deletingPathExtension().lastPathComponent,
                          artist: "Artista desconocido",
                          album: "",
                          duration: 0)
        let asset = AVURLAsset(url: url)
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
        let asset = AVURLAsset(url: url)
        guard let meta = try? await asset.load(.commonMetadata),
              let item = AVMetadataItem.metadataItems(from: meta, filteredByIdentifier: .commonIdentifierArtwork).first,
              let data = try? await item.load(.dataValue) else { return nil }
        return UIImage(data: data)
    }

    private static func string(_ items: [AVMetadataItem], _ id: AVMetadataIdentifier) async -> String? {
        guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id).first else { return nil }
        return try? await item.load(.stringValue)
    }
}
