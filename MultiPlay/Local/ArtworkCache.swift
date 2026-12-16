import UIKit

/// Caché de miniaturas de carátulas para las listas.
final class ArtworkCache {
    static let shared = ArtworkCache()

    private let cache = NSCache<NSString, UIImage>()
    private let none = UIImage()   // marca "sin carátula" para no volver a buscarla

    private init() { cache.countLimit = 500 }

    func thumbnail(for track: Track) async -> UIImage? {
        let key = track.id as NSString
        if let hit = cache.object(forKey: key) { return hit === none ? nil : hit }

        var image: UIImage?
        switch track.origin {
        case .library:
            // La app Música a veces devuelve la carátula a tamaño completo: se reduce (fuera del hilo principal).
            let raw = await MainActor.run { track.mediaItem?.artwork?.image(at: CGSize(width: 120, height: 120)) }
            if let raw {
                image = raw.size.width > 200 ? (raw.preparingThumbnail(of: CGSize(width: 180, height: 180)) ?? raw) : raw
            }
        case .file:
            if let full = await track.loadArtwork() {
                image = full.preparingThumbnail(of: CGSize(width: 120, height: 120)) ?? full
            }
        }
        cache.setObject(image ?? none, forKey: key)
        return image
    }
}

/// Carátula a tamaño completo de cualquier elemento (para "Ahora suena" y la pantalla de bloqueo).
enum ArtworkLoader {
    static func image(for item: MediaItem) async -> UIImage? {
        switch item.kind {
        case .local:
            guard let track = await MainActor.run(body: { item.track }) else { return nil }
            return await track.loadArtwork()
        default:
            guard let url = item.artworkURL else { return nil }
            return await RemoteImageCache.shared.image(url, maxPixel: 1000)
        }
    }
}
