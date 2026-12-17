import WebKit

/// Bloqueo de anuncios en tres capas, como Brave en el iPhone:
/// 1. Reglas de red de WebKit (WKContentRuleList): las peticiones a servidores de anuncios no salen del móvil.
/// 2. Reglas visuales: los huecos y banners de anuncios se ocultan.
/// 3. Dentro de la página (PageScripts): se quitan los anuncios de la respuesta del reproductor antes de
///    que YouTube los vea (la técnica «json-prune» de Brave/uBlock), y si aun así aparece uno, se salta.
enum AdBlock {
    static let identifier = "PrismaAdBlock-v1"

    private static let blockedHosts = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "googletagservices.com",
        "googletagmanager.com", "google-analytics.com", "adservice.google.com", "imasdk.googleapis.com",
        "2mdn.net", "adnxs.com", "moatads.com", "scorecardresearch.com", "pubads.g.doubleclick.net"
    ]

    private static let blockedPaths = [
        "youtube\\.com/api/stats/ads", "youtube\\.com/pagead/", "youtube\\.com/ptracking",
        "youtube\\.com/get_midroll_", "youtube\\.com/api/stats/qoe\\?.*adformat", "youtube\\.com/youtubei/v1/log_event"
    ]

    private static let hiddenSelectors = [
        "ytm-promoted-sparkles-web-renderer", "ytm-promoted-video-renderer", "ytm-companion-ad-renderer",
        "ytm-banner-promo-renderer", "ytm-display-ad-renderer", "ytm-in-feed-ad-layout-renderer",
        "ytm-ad-slot-renderer", "ad-slot-renderer", "ytm-promoted-sparkles-text-search-renderer",
        "ytm-statement-banner-renderer", "ytm-mealbar-promo-renderer", "ytm-enforcement-message-view-model",
        "ytd-ad-slot-renderer", "ytd-banner-promo-renderer", "ytd-in-feed-ad-layout-renderer",
        "ytd-promoted-sparkles-web-renderer", "ytd-display-ad-renderer", "ytd-enforcement-message-view-model",
        "#player-ads", "#masthead-ad", ".ytp-ad-overlay-container", ".ytp-ad-message-container",
        ".ytp-ad-image-overlay", ".ytp-ad-text-overlay", ".mealbar-promo-renderer", "ytm-app-promo-renderer"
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
        rules.append([
            "trigger": ["url-filter": ".*", "if-domain": ["*youtube.com"]],
            "action": ["type": "css-display-none", "selector": hiddenSelectors.joined(separator: ", ")]
        ])
        let data = try! JSONSerialization.data(withJSONObject: rules)
        return String(data: data, encoding: .utf8)!
    }

    /// Prepara las reglas (la primera vez se compilan; después se reutilizan) y las añade al navegador.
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

/// Lo que se ejecuta dentro de la página de YouTube.
enum PageScripts {
    /// Antes que el código de YouTube.
    static let atStart = #"""
    (function () {
      if (window.__prisma) return;
      var S = { userPaused: false, adMuted: false, inAd: false, lastKey: '' };
      function post(m) { try { window.webkit.messageHandlers.prisma.postMessage(m); } catch (e) {} }
      function vid() { return document.querySelector('video'); }
      function adShowing() {
        var p = document.querySelector('.html5-video-player, #movie_player');
        return !!(p && (p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting')));
      }
      function tryPlay(v) { if (!v) return; var r = v.play(); if (r && r.catch) r.catch(function () {}); }

      // 1) YouTube pausa al dejar de ver la página: se le dice que siempre está a la vista.
      var realHidden = null;
      try { realHidden = Object.getOwnPropertyDescriptor(Document.prototype, 'hidden').get; } catch (e) {}
      try {
        Object.defineProperty(document, 'hidden', { configurable: true, get: function () { return false; } });
        Object.defineProperty(document, 'webkitHidden', { configurable: true, get: function () { return false; } });
        Object.defineProperty(document, 'visibilityState', { configurable: true, get: function () { return 'visible'; } });
      } catch (e) {}
      function reallyHidden() { try { return !!(realHidden && realHidden.call(document)); } catch (e) { return false; } }
      var hiddenAt = 0;
      ['visibilitychange', 'webkitvisibilitychange'].forEach(function (t) {
        document.addEventListener(t, function (e) {
          if (reallyHidden()) hiddenAt = Date.now();
          e.stopImmediatePropagation();
        }, true);
      });
      // ¿Esta pausa la ha hecho iOS al bloquear la pantalla o salir de la app (hace menos de 6 s)?
      function justLeft() {
        var t = Math.max(window.__prismaBG || 0, hiddenAt);
        return t > 0 && Date.now() - t < 6000;
      }

      // 2) Anuncios fuera de la respuesta del reproductor (como Brave/uBlock: json-prune).
      var AD_KEYS = ['adPlacements', 'adSlots', 'playerAds', 'adBreakHeartbeatParams'];
      function prune(o, depth) {
        depth = depth || 0;
        if (!o || typeof o !== 'object' || depth > 3) return o;
        try {
          for (var i = 0; i < AD_KEYS.length; i++) { if (AD_KEYS[i] in o) delete o[AD_KEYS[i]]; }
          if (o.playerResponse) prune(o.playerResponse, depth + 1);
          if (o.response) prune(o.response, depth + 1);
          if (Array.isArray(o)) { for (var j = 0; j < o.length; j++) { if (o[j] && o[j].playerResponse) prune(o[j].playerResponse, depth + 1); } }
        } catch (e) {}
        return o;
      }
      var origParse = JSON.parse;
      JSON.parse = function () { return prune(origParse.apply(this, arguments)); };
      try {
        var origJson = Response.prototype.json;
        Response.prototype.json = function () { return origJson.apply(this, arguments).then(function (o) { return prune(o); }); };
      } catch (e) {}
      try {
        var ipr;
        Object.defineProperty(window, 'ytInitialPlayerResponse', {
          configurable: true, get: function () { return ipr; }, set: function (v) { ipr = prune(v); } });
      } catch (e) {}

      // 3) Si aun así aparece un anuncio: se salta (sin sonido mientras dura).
      setInterval(function () {
        var v = vid();
        if (adShowing()) {
          var b = document.querySelector('.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button, .ytp-ad-skip-button-container button');
          if (b) b.click();
          if (v) {
            if (!v.muted) { v.muted = true; S.adMuted = true; }
            if (isFinite(v.duration) && v.duration > 0 && v.currentTime < v.duration - 0.3) v.currentTime = v.duration - 0.1;
          }
          if (!S.inAd) { S.inAd = true; post({ ev: 'ad' }); }
        } else {
          S.inAd = false;
          if (S.adMuted && v) { v.muted = false; S.adMuted = false; }
        }
        // Aviso de «bloqueador de anuncios» que pausa el vídeo: fuera, y sigue sonando.
        var enf = document.querySelector('ytm-enforcement-message-view-model, ytd-enforcement-message-view-model');
        if (enf) {
          var box = enf.closest('tp-yt-paper-dialog, ytm-dialog, dialog, bottom-sheet-container') || enf;
          box.remove();
          S.userPaused = false;
          tryPlay(v);
        }
      }, 250);

      // 4) Quién pausó: el usuario (no se reanuda) o iOS al bloquear/salir (se reanuda).
      document.addEventListener('pause', function (e) {
        var v = e.target;
        if (!(v instanceof HTMLMediaElement) || v.ended || adShowing()) return;
        if (justLeft() || (window.__prismaBG && reallyHidden())) {
          // Se espera un instante: si fue una llamada o se quitaron los auriculares, la app avisa antes.
          setTimeout(function () { if (!S.userPaused && !window.__prismaHold && justLeft()) tryPlay(v); }, 350);
        } else if (!window.__prismaHold) {
          S.userPaused = true;
          post({ ev: 'userPause' });
        }
      }, true);
      document.addEventListener('play', function (e) {
        if (!(e.target instanceof HTMLMediaElement)) return;
        S.userPaused = false;
        S.lastKey = '';
        post({ ev: 'userPlay' });
      }, true);

      // 5) Botones de la pantalla bloqueada (y Centro de control).
      function clickNext() {
        var nodes = document.querySelectorAll('button, a');
        for (var i = 0; i < nodes.length; i++) {
          var l = (nodes[i].getAttribute('aria-label') || '').toLowerCase();
          if (/(^|\s)(next|siguiente|pr[oó]ximo)/.test(l)) { nodes[i].click(); return; }
        }
        var v = vid();
        if (v && isFinite(v.duration) && v.duration > 1) v.currentTime = v.duration - 0.2;
      }
      try {
        var ms = navigator.mediaSession;
        if (ms && ms.setActionHandler) {
          var orig = ms.setActionHandler.bind(ms);
          var yt = {};
          var mine = {
            play: function (d) { S.userPaused = false; post({ ev: 'userPlay' }); if (yt.play) yt.play(d); else tryPlay(vid()); },
            pause: function (d) { S.userPaused = true; post({ ev: 'remotePause' }); if (yt.pause) yt.pause(d); else { var v = vid(); if (v) v.pause(); } },
            nexttrack: function (d) { if (yt.nexttrack) yt.nexttrack(d); else clickNext(); },
            previoustrack: function (d) {
              var v = vid();
              if (v && v.currentTime > 3) v.currentTime = 0;
              else if (yt.previoustrack) yt.previoustrack(d);
              else if (v) v.currentTime = 0;
            },
            seekto: function (d) { var v = vid(); if (v && d && typeof d.seekTime === 'number') v.currentTime = d.seekTime; }
          };
          ms.setActionHandler = function (action, handler) {
            if (Object.prototype.hasOwnProperty.call(mine, action)) { yt[action] = handler; return; }
            try { orig(action, handler); } catch (e) {}
          };
          Object.keys(mine).forEach(function (a) { try { orig(a, mine[a]); } catch (e) {} });
          ['seekforward', 'seekbackward'].forEach(function (a) { try { orig(a, null); } catch (e) {} });
        }
      } catch (e) {}

      // 6) Lo que suena, para la app.
      setInterval(function () {
        var v = vid();
        var playing = !!(v && !v.paused && !v.ended && !adShowing());
        var title = (document.title || '').replace(/\s*-\s*YouTube\s*$/, '');
        var key = playing + '|' + title;
        if (key !== S.lastKey) { S.lastKey = key; post({ ev: 'state', playing: playing, title: title }); }
      }, 700);

      window.__prismaBG = false;
      window.__prisma = {
        play: function () { S.userPaused = false; tryPlay(vid()); },
        pause: function () { S.userPaused = true; var v = vid(); if (v) v.pause(); },
        resume: function () { S.userPaused = false; var v = vid(); if (v && v.paused && !v.ended) tryPlay(v); },
        next: clickNext
      };
    })();
    """#
}
