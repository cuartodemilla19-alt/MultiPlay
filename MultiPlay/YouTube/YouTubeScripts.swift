import Foundation

/// JavaScript que se inyecta en las páginas de YouTube.
enum YouTubeScripts {

    /// Se ejecuta antes que el código de YouTube.
    static let documentStart = #"""
    (function () {
      // 1) La página siempre "visible": YouTube no pausa al bloquear la pantalla.
      try {
        Object.defineProperty(document, 'hidden', { get: function () { return false; }, configurable: true });
        Object.defineProperty(document, 'webkitHidden', { get: function () { return false; }, configurable: true });
        Object.defineProperty(document, 'visibilityState', { get: function () { return 'visible'; }, configurable: true });
      } catch (e) {}
      ['visibilitychange', 'webkitvisibilitychange'].forEach(function (ev) {
        window.addEventListener(ev, function (e) { e.stopImmediatePropagation(); }, true);
        document.addEventListener(ev, function (e) { e.stopImmediatePropagation(); }, true);
      });

      // 2) Guardar los manejadores de Media Session para "siguiente"/"anterior".
      var handlers = {};
      window.__mpAction = function (action) {
        if (handlers[action]) { try { handlers[action]({ action: action }); return true; } catch (e) {} }
        var sel = action === 'nexttrack'
          ? '.ytp-next-button, ytmusic-player-bar .next-button, button[aria-label="Next video"], button[aria-label="Siguiente vídeo"], button[aria-label="Siguiente"]'
          : 'ytmusic-player-bar .previous-button, button[aria-label="Previous video"], button[aria-label="Vídeo anterior"], button[aria-label="Anterior"]';
        var b = document.querySelector(sel);
        if (b) { b.click(); return true; }
        if (action === 'previoustrack') { history.back(); return true; }
        return false;
      };
      if (navigator.mediaSession && navigator.mediaSession.setActionHandler) {
        var orig = navigator.mediaSession.setActionHandler.bind(navigator.mediaSession);
        navigator.mediaSession.setActionHandler = function (action, handler) {
          handlers[action] = handler;
          try { return orig(action, handler); } catch (e) {}
        };
      }

      // 3) Quitar los anuncios de las respuestas del reproductor (como "json-prune" de uBlock).
      var AD_KEYS = ['adPlacements', 'adSlots', 'playerAds', 'adBreakHeartbeatParams'];
      function prune(o) {
        if (!o || typeof o !== 'object') return o;
        if (Array.isArray(o)) { o.forEach(prune); return o; }
        AD_KEYS.forEach(function (k) { if (k in o) delete o[k]; });
        if (o.playerResponse) prune(o.playerResponse);
        return o;
      }
      var origParse = JSON.parse;
      JSON.parse = function () { return prune(origParse.apply(this, arguments)); };
      var origJson = Response.prototype.json;
      Response.prototype.json = function () { return origJson.apply(this, arguments).then(prune); };
      var _ipr;
      try {
        Object.defineProperty(window, 'ytInitialPlayerResponse', {
          configurable: true,
          get: function () { return _ipr; },
          set: function (v) { _ipr = prune(v); }
        });
      } catch (e) {}
    })();
    """#

    /// Se ejecuta con la página cargada: salta anuncios residuales y reporta el estado a Swift.
    static let documentEnd = #"""
    (function () {
      if (window.__mpInstalled) return;
      window.__mpInstalled = true;

      function post(m) { try { window.webkit.messageHandlers.mp.postMessage(m); } catch (e) {} }
      function video() { return document.querySelector('video'); }

      function handleAds() {
        var v = video();
        var p = document.querySelector('#movie_player, .html5-video-player');
        var ad = !!(p && (p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting')));
        if (v && ad) {
          if (!v.__mpAd) { v.__mpAd = true; v.__mpWasMuted = v.muted; }
          v.muted = true;
          if (isFinite(v.duration) && v.duration > 0 && v.currentTime < v.duration - 0.1) {
            v.currentTime = v.duration - 0.05;
          }
        } else if (v && v.__mpAd) {
          v.__mpAd = false;
          v.muted = !!v.__mpWasMuted;
        }
        var skip = document.querySelector('.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button, .ytp-ad-skip-button-slot button');
        if (skip) skip.click();
        return ad;
      }

      function report() {
        var ad = handleAds();
        var v = video();
        var md = navigator.mediaSession && navigator.mediaSession.metadata;
        var art = '';
        if (md && md.artwork && md.artwork.length) art = md.artwork[md.artwork.length - 1].src;
        post({
          title: (md && md.title) || document.title.replace(/ - YouTube( Music)?$/, ''),
          artist: (md && md.artist) || '',
          artwork: art,
          currentTime: v ? (v.currentTime || 0) : 0,
          duration: v && isFinite(v.duration) ? v.duration : 0,
          paused: v ? v.paused : true,
          ad: ad
        });
      }

      setInterval(report, 500);
      document.addEventListener('play', report, true);
      document.addEventListener('pause', report, true);
    })();
    """#
}
