import Foundation

/// Reglas de bloqueo nativas de WebKit (WKContentRuleList), el mismo mecanismo
/// que usan Brave y los bloqueadores de Safari en iOS. Se aplican a nivel de red
/// antes de que la petición salga del teléfono.
enum AdBlockRules {
    static let identifier = "MultiPlayAdBlock-v3"   // súbelo (v4, v5…) si cambias las reglas

    /// Dominios de publicidad y rastreo bloqueados por completo.
    private static let blockedHosts = [
        "doubleclick.net",
        "googlesyndication.com",
        "googleadservices.com",
        "googletagservices.com",
        "googletagmanager.com",
        "google-analytics.com",
        "adservice.google.com",
        "imasdk.googleapis.com",
        "2mdn.net",
        "adnxs.com",
        "moatads.com",
        "scorecardresearch.com"
    ]

    /// Rutas de anuncios/telemetría dentro de youtube.com.
    private static let blockedURLPatterns = [
        "youtube\\.com/api/stats/ads",
        "youtube\\.com/pagead/",
        "youtube\\.com/ptracking",
        "youtube\\.com/get_midroll_"
    ]

    /// Elementos de anuncios que se ocultan con CSS.
    static let cosmeticSelectors = [
        "ytm-promoted-sparkles-web-renderer",
        "ytm-promoted-video-renderer",
        "ytm-companion-ad-renderer",
        "ytm-banner-promo-renderer",
        "ad-slot-renderer",
        "ytd-ad-slot-renderer",
        "ytd-banner-promo-renderer",
        "ytd-in-feed-ad-layout-renderer",
        "ytd-promoted-sparkles-web-renderer",
        "ytm-statement-banner-renderer",
        "#player-ads",
        "#masthead-ad",
        ".ytp-ad-overlay-container",
        ".ytp-ad-message-container",
        "ytmusic-mealbar-promo-renderer",
        "ytm-display-ad-renderer",
        "ytm-in-feed-ad-layout-renderer",
        "ytm-ad-slot-renderer",
        "ytm-promoted-sparkles-text-search-renderer",
        "ytd-display-ad-renderer",
        "ytd-promoted-video-renderer",
        "ytd-player-legacy-desktop-watch-ads-renderer",
        "ytd-enforcement-message-view-model",
        "ytm-enforcement-message-view-model",
        ".ytp-ad-image-overlay",
        ".ytp-ad-text-overlay"
    ]

    static var json: String {
        var rules: [[String: Any]] = []

        for host in blockedHosts {
            let escaped = NSRegularExpression.escapedPattern(for: host)
            rules.append([
                "trigger": ["url-filter": "^https?://([^/]+\\.)?\(escaped)[:/]"],
                "action": ["type": "block"]
            ])
        }
        for pattern in blockedURLPatterns {
            rules.append([
                "trigger": ["url-filter": pattern],
                "action": ["type": "block"]
            ])
        }
        rules.append([
            "trigger": ["url-filter": ".*", "if-domain": ["*youtube.com"]],
            "action": ["type": "css-display-none", "selector": cosmeticSelectors.joined(separator: ", ")]
        ])

        let data = try! JSONSerialization.data(withJSONObject: rules)
        return String(data: data, encoding: .utf8)!
    }
}
