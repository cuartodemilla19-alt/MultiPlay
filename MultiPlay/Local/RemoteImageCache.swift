import ImageIO
import UIKit

/// Imágenes de internet (carátulas de YouTube, SoundCloud y radios).
///
/// Se descargan una sola vez (caché en disco), se reducen al tamaño con el que se muestran
/// fuera del hilo principal y se guardan ya decodificadas en memoria: al desplazar las
/// listas no se vuelve a descargar ni a decodificar nada.
final class RemoteImageCache {
    static let shared = RemoteImageCache()

    private let memory = NSCache<NSString, UIImage>()
    private let session: URLSession
    /// Descargas en curso (solo se tocan desde el hilo principal): dos vistas con la misma
    /// carátula comparten la descarga.
    private var inFlight: [NSString: Task<UIImage?, Never>] = [:]

    private init() {
        memory.totalCostLimit = 60 * 1024 * 1024
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 150 * 1024 * 1024,
                                   diskPath: "remote-images")
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 15
        session = URLSession(configuration: config)
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.memory.removeAllObjects()
        }
    }

    /// La imagen si ya está en memoria (para pintarla sin parpadeo).
    func cached(_ url: URL, maxPixel: Int) -> UIImage? {
        memory.object(forKey: key(url, maxPixel))
    }

    @MainActor
    func image(_ url: URL, maxPixel: Int) async -> UIImage? {
        let k = key(url, maxPixel)
        if let hit = memory.object(forKey: k) { return hit }
        if let running = inFlight[k] { return await running.value }
        let session = self.session
        let task = Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let (data, _) = try? await session.data(from: url) else { return nil }
            return RemoteImageCache.downsample(data, maxPixel: maxPixel)
        }
        inFlight[k] = task
        let image = await task.value
        inFlight[k] = nil
        if let image, let cg = image.cgImage {
            memory.setObject(image, forKey: k, cost: cg.bytesPerRow * cg.height)
        }
        return image
    }

    /// Decodifica directamente a tamaño reducido (mucha menos memoria que UIImage(data:)).
    static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: cg)
    }

    private func key(_ url: URL, _ maxPixel: Int) -> NSString {
        "\(maxPixel)|\(url.absoluteString)" as NSString
    }
}
