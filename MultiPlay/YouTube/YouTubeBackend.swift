import WebKit

/// Quién toca cada canción de YouTube: el motor rápido (`YouTubeEngine`) o, si el vídeo no lo
/// admite o el motor está apagado en Ajustes, la web de YouTube de siempre (`YouTubeController`).
/// El reproductor de la app solo habla con esto.
enum YouTubeBackend {
    private static var engine: YouTubeEngine { .shared }
    private static var page: YouTubeController { .shared }

    /// La canción actual la tiene el motor rápido.
    static var engineActive: Bool { engine.item != nil }

    static func load(_ item: MediaItem, autoplay: Bool, startAt: Double) {
        if engine.canPlay(item) {
            page.stopBackend()
            engine.load(item, autoplay: autoplay, startAt: startAt)
        } else {
            engine.stop()
            page.loadSong(item, autoplay: autoplay, startAt: startAt)
        }
    }

    static func hasLoaded(_ item: MediaItem) -> Bool {
        engine.item?.ref == item.ref || page.nativeID == item.ref
    }

    static func pause() {
        if engineActive { engine.pause() } else { page.pauseBackend() }
    }

    static func resume() {
        if engineActive { engine.resume() } else { page.resumeBackend() }
    }

    static func seek(to t: Double) {
        if engineActive { engine.seek(to: t) } else { page.seekBackend(to: t) }
    }

    static func stop() {
        engine.stop()
        page.stopBackend()
    }

    static func applyRate() {
        engine.applyRate()
        page.applyRate()
    }

    static func prewarm(videoID id: String, startAt: Double) {
        if YouTubeEngine.isEnabled {
            engine.prewarm(videoID: id, startAt: startAt)
        } else {
            page.prewarm(videoID: id, startAt: startAt)
        }
    }

    /// Si de verdad suena ahora mismo.
    static var isAudible: Bool { engineActive ? engine.isAudible : page.pageIsPlaying }

    static func setInterrupted(_ on: Bool) {
        engine.setInterrupted(on)
        page.setInterrupted(on)
    }

    static func resumeIfStopped() {
        if engineActive { engine.resumeIfStopped() } else { page.resumeIfStopped() }
    }

    /// Siguiente/Anterior para la pantalla bloqueada.
    static func syncQueue() {
        engine.syncQueue()
        page.scheduleQueueSync()
    }

    /// Lo que se ve en modo Vídeo.
    static var surfaceWebView: WKWebView { engineActive ? engine.webView : page.webView }
}

extension YouTubeBackend {
    /// Ajustes → Limpiar caché de YouTube: borra lo que YouTube y Google guardaron en la app
    /// (cookies, caché, almacenamiento) y vuelve a preparar los dos reproductores desde cero.
    static func clearCache(completion: @escaping () -> Void) {
        DiagLog.shared.add("Limpiando la caché de YouTube")
        URLCache.shared.removeAllCachedResponses()
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let wanted = ["youtube", "google", "ytimg", "ggpht", "doubleclick", "multiplay", "prisma"]
        store.fetchDataRecords(ofTypes: types) { records in
            let mine = records.filter { r in wanted.contains { r.displayName.lowercased().contains($0) } }
            store.removeData(ofTypes: types, for: mine) {
                DispatchQueue.main.async {
                    DiagLog.shared.add("Caché de YouTube limpia (\(mine.count) sitios)")
                    YouTubeEngine.shared.resetAfterCacheClear()
                    YouTubeController.shared.reload()
                    completion()
                }
            }
        }
    }
}
