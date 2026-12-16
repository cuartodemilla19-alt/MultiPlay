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
            image = await MainActor.run { track.mediaItem?.artwork?.image(at: CGSize(width: 120, height: 120)) }
        case .file:
            if let full = await track.loadArtwork() {
                image = full.preparingThumbnail(of: CGSize(width: 120, height: 120)) ?? full
            }
        }
        cache.setObject(image ?? none, forKey: key)
        return image
    }
}
