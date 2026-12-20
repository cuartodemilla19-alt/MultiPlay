import Foundation

/// Reglas de seguridad de lo que Prisma abre y escucha de internet.
///
/// - El reproductor web solo puede ser nuestra página (https://localhost/) con el reproductor oficial
///   de YouTube dentro: nada de otras páginas, enlaces a otras apps ni ventanas nuevas.
/// - Solo se aceptan mensajes de nuestra página y del reproductor de YouTube.
/// - Las carátulas se bajan solo por https y con un tamaño máximo.
enum WebGuard {
    /// Esquemas permitidos dentro del reproductor (marcos internos de YouTube incluidos).
    private static let frameSchemes: Set<String> = ["https", "about", "blob"]

    /// ¿Se deja navegar al reproductor a esta dirección?
    /// `mainFrame`: la página principal (o una ventana nueva); si no, un marco interno.
    static func allowsNavigation(to url: URL?, mainFrame: Bool) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased() else { return false }
        if mainFrame {
            if scheme == "about" { return url.absoluteString == "about:blank" }
            return scheme == "https" && url.host?.lowercased() == YouTubePlayer.pageOrigin.host
        }
        return frameSchemes.contains(scheme)
    }

    /// ¿Viene el mensaje de nuestra página o del reproductor de YouTube?
    static func trustsMessage(scheme: String, host: String) -> Bool {
        guard scheme.lowercased() == "https" else { return false }
        let host = host.lowercased()
        if host == YouTubePlayer.pageOrigin.host { return true }
        return ["www.youtube-nocookie.com", "youtube-nocookie.com", "www.youtube.com", "youtube.com", "m.youtube.com"]
            .contains(host)
    }

    /// Carátulas: solo https.
    static func allowsImage(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false
    }

    /// Tamaño máximo de una carátula descargada.
    static let maxImageBytes = 8 * 1024 * 1024

    /// Nombre seguro para un archivo importado: sin rutas, sin empezar por punto y no demasiado largo.
    static func safeFileName(_ name: String) -> String {
        var clean = (name as NSString).lastPathComponent
            .components(separatedBy: CharacterSet(charactersIn: "/\\:\0")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while clean.hasPrefix(".") { clean.removeFirst() }
        if clean.isEmpty { clean = "Canción" }
        if clean.count > 120 {
            let ext = (clean as NSString).pathExtension
            let base = String((clean as NSString).deletingPathExtension.prefix(110))
            clean = ext.isEmpty ? base : base + "." + ext
        }
        return clean
    }

    /// ¿Está `url` dentro de `folder`? (para no borrar nada fuera de la carpeta de música)
    static func isInside(_ url: URL, folder: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }
}

/// Límite de peticiones: si algo se descontrola (un bucle, el DJ pidiendo sin parar), Prisma espera
/// en vez de bombardear a YouTube, que podría bloquear tu conexión.
actor RequestLimiter {
    static let youtube = RequestLimiter(limit: 30, per: 10)

    private let limit: Int
    private let window: TimeInterval
    private var stamps: [Date] = []
    private(set) var waits = 0

    init(limit: Int, per window: TimeInterval) {
        self.limit = max(1, limit)
        self.window = window
    }

    /// Espera, si hace falta, hasta que haya hueco para una petición más.
    func acquire() async {
        while true {
            let now = Date()
            stamps.removeAll { now.timeIntervalSince($0) >= window }
            if stamps.count < limit {
                stamps.append(now)
                return
            }
            waits += 1
            let wait = window - now.timeIntervalSince(stamps[0]) + 0.01
            try? await Task.sleep(nanoseconds: UInt64(max(wait, 0.01) * 1_000_000_000))
        }
    }
}
