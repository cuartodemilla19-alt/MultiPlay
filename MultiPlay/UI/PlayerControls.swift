import ImageIO
import SwiftUI
import UIKit

/// De dónde sale la carátula: una canción guardada o una imagen de internet (YouTube).
enum ArtworkSource: Equatable {
    case song(Song?)
    case url(URL?)
}

/// Una canción de la cola («A continuación»).
struct QueueEntry: Identifiable {
    let id: String
    let position: Int
    let title: String
    let artist: String
    let artwork: ArtworkSource
}

/// Lo que la interfaz necesita de un reproductor. La música guardada y YouTube se ven y se
/// controlan igual: mini reproductor, pantalla completa y cola.
protocol PlayerControls: ObservableObject {
    var nowTitle: String { get }
    var nowArtist: String { get }
    var nowArtwork: ArtworkSource { get }
    var sourceLabel: String { get }
    var hasTrack: Bool { get }
    var isPlaying: Bool { get }
    var isBuffering: Bool { get }
    var elapsed: Double { get }
    var duration: Double { get }
    var shuffle: Bool { get }
    var repeatMode: RepeatMode { get }
    var upNext: [QueueEntry] { get }
    /// Número de la canción en la cola (desde 1) y cuántas hay.
    var trackNumber: Int { get }
    var trackCount: Int { get }
    /// «Me gusta» de la canción que suena.
    var isLiked: Bool { get }
    func toggleLike()
    func toggle()
    func next()
    func previous()
    func seek(to seconds: Double)
    func toggleShuffle()
    func cycleRepeat()
    func jump(to position: Int)
}

extension LocalPlayer: PlayerControls {
    var nowTitle: String { current?.title ?? "" }
    var nowArtist: String { current?.artist ?? "" }
    var nowArtwork: ArtworkSource { .song(current) }
    var sourceLabel: String { "Tu música" }
    var hasTrack: Bool { current != nil }
    var trackNumber: Int { current == nil ? 0 : index + 1 }
    var trackCount: Int { queue.count }
    var isBuffering: Bool { false }
    var isLiked: Bool { LocalLikes.shared.isLiked(current) }
    func toggleLike() {
        guard let song = current else { return }
        LocalLikes.shared.toggle(song)
    }
    var upNext: [QueueEntry] {
        guard index + 1 < queue.count else { return [] }
        return (index + 1..<min(queue.count, index + 51)).map { i in
            QueueEntry(id: "\(i)-\(queue[i].id)", position: i, title: queue[i].title,
                       artist: queue[i].artist, artwork: .song(queue[i]))
        }
    }
}

extension YouTubePlayer: PlayerControls {
    var nowTitle: String { current?.title ?? "" }
    var nowArtist: String { current?.artist ?? "" }
    var nowArtwork: ArtworkSource { .url(current?.thumbnailURL) }
    var sourceLabel: String { "Unlimited" }
    var hasTrack: Bool { current != nil }
    var trackNumber: Int { current == nil ? 0 : index + 1 }
    var trackCount: Int { queue.count }
    var isLiked: Bool { YouTubeLibrary.shared.isFavorite(current) }
    func toggleLike() {
        guard let song = current else { return }
        YouTubeLibrary.shared.toggleFavorite(song)
    }
    var upNext: [QueueEntry] {
        guard index + 1 < queue.count else { return [] }
        return (index + 1..<min(queue.count, index + 51)).map { i in
            QueueEntry(id: "\(i)-\(queue[i].id)", position: i, title: queue[i].title,
                       artist: queue[i].artist, artwork: .url(queue[i].thumbnailURL))
        }
    }
}

/// Carátula de cualquier origen.
struct CoverArt: View {
    let source: ArtworkSource
    var size: CGFloat
    var radius: CGFloat = 8

    var body: some View {
        switch source {
        case .song(let song):
            Artwork(song: song, size: size, radius: radius)
        case .url(let url):
            RemoteArtwork(url: url, size: size, radius: radius)
        }
    }
}

/// Carátula descargada de internet (con caché en memoria).
struct RemoteArtwork: View {
    let url: URL?
    var size: CGFloat
    var radius: CGFloat = 8
    @State private var image: UIImage?

    init(url: URL?, size: CGFloat, radius: CGFloat = 8) {
        self.url = url
        self.size = size
        self.radius = radius
        _image = State(initialValue: RemoteImages.shared.cached(url))
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Theme.accent.opacity(0.35)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.38, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .task(id: url) {
            image = RemoteImages.shared.cached(url)
            if image == nil, let url { image = await RemoteImages.shared.image(for: url) }
        }
    }
}

/// Descomprime imágenes reduciéndolas (las carátulas incrustadas pueden medir 3000 px).
enum ImageDecoding {
    static func decode(_ data: Data, maxPixels: CGFloat) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return UIImage(data: data) }
        let thumb = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                     kCGImageSourceCreateThumbnailWithTransform: true,
                     kCGImageSourceShouldCacheImmediately: true,
                     kCGImageSourceThumbnailMaxPixelSize: maxPixels] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumb) else { return UIImage(data: data) }
        return UIImage(cgImage: cg)
    }

    /// Versión diminuta para fondos difuminados (barata de dibujar).
    static func tiny(_ image: UIImage, side: CGFloat = 36) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
    }
}

final class RemoteImages {
    static let shared = RemoteImages()
    private let cache = NSCache<NSURL, UIImage>()

    init() { cache.countLimit = 200 }

    func cached(_ url: URL?) -> UIImage? {
        guard let url else { return nil }
        return cache.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        guard WebGuard.allowsImage(url),
              let result = try? await URLSession.shared.data(from: url),
              result.0.count <= WebGuard.maxImageBytes else { return nil }
        // Se descomprime fuera del hilo principal: así no da tirones al aparecer al deslizar.
        guard let image = await Task.detached(priority: .userInitiated, operation: {
            ImageDecoding.decode(result.0, maxPixels: 700)
        }).value else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }

    /// La carátula si ya está en memoria (sin esperar).
    func cachedImage(for source: ArtworkSource) -> UIImage? {
        switch source {
        case .song(let song): return ArtworkLoader.shared.cached(song)
        case .url(let url): return cached(url)
        }
    }

    /// Imagen para el fondo difuminado de la pantalla completa.
    func image(for source: ArtworkSource) async -> UIImage? {
        switch source {
        case .song(let song): return await ArtworkLoader.shared.image(for: song)
        case .url(let url):
            guard let url else { return nil }
            return await image(for: url)
        }
    }
}
