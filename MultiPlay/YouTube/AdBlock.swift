import WebKit

/// Bloqueo de anuncios y rastreadores a nivel de red, como Brave: las peticiones a servidores de
/// anuncios no salen del móvil (reglas de contenido de WebKit).
///
/// El reproductor integrado de YouTube en modo de privacidad ya no pide anuncios (comprobado:
/// 0 peticiones de anuncios en 20 canciones); esto es una segunda barrera. Si aun así se colara
/// uno, player.js lo silencia y lo salta.
enum AdBlock {
    static let identifier = "PrismaAdBlock-v2"

    static let blockedHosts = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "googletagservices.com",
        "googletagmanager.com", "google-analytics.com", "adservice.google.com", "imasdk.googleapis.com",
        "2mdn.net", "adnxs.com", "moatads.com", "scorecardresearch.com"
    ]

    /// Rutas de anuncios dentro de YouTube (las de estadísticas normales no se tocan: YouTube las necesita).
    static let blockedPaths = [
        "youtube(-nocookie)?\\.com/api/stats/ads",
        "youtube(-nocookie)?\\.com/pagead/",
        "youtube(-nocookie)?\\.com/get_midroll_"
    ]

    static var rulesJSON: String {
        var rules: [[String: Any]] = []
        for host in blockedHosts {
            rules.append([
                "trigger": ["url-filter": "^https?://([^/]+\\.)?\(NSRegularExpression.escapedPattern(for: host))[:/]"],
                "action": ["type": "block"]
            ])
        }
        for path in blockedPaths {
            rules.append(["trigger": ["url-filter": path], "action": ["type": "block"]])
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let json = String(data: data, encoding: .utf8) else { return "[]" }
        return json
    }

    /// Prepara las reglas (la primera vez se compilan; después se reutilizan) y las añade.
    static func install(into controller: WKUserContentController, completion: @escaping (Bool) -> Void) {
        guard let store = WKContentRuleListStore.default() else { completion(false); return }
        store.lookUpContentRuleList(forIdentifier: identifier) { existing, _ in
            if let existing {
                DispatchQueue.main.async { controller.add(existing); completion(true) }
                return
            }
            store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: rulesJSON) { list, error in
                DispatchQueue.main.async {
                    if let list { controller.add(list) }
                    if let error { Log.add("Reglas de bloqueo: \(error.localizedDescription)") }
                    completion(list != nil)
                }
            }
        }
    }
}
