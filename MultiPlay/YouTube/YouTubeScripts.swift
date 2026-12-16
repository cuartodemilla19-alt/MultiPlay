import Foundation

/// JavaScript que se inyecta en las páginas de YouTube.
enum YouTubeScripts {

    /// Indica a los scripts si el bloqueo de anuncios está activo e inicializa el contador.
    static func flag(blocking: Bool) -> String {
        "window.__mpBlock = \(blocking ? "true" : "false"); window.__mpStats = { pruned: 0, skipped: 0 };"
    }

    /// Reanuda el vídeo si se pausó sin que lo pidiera el usuario (lo usa Swift al pasar a segundo plano).
    static let resumeIfPaused = """
    (function () {
      var v = document.querySelector('video');
      if (!v || !v.paused || v.ended) return;
      if (window.__mpUserPause && Date.now() - window.__mpUserPause < 3000) return;
      var p = v.play(); if (p && p.catch) p.catch(function () {});
    })();
    """

    /// Siempre activo, antes que el código de YouTube:
    /// - página siempre "visible" y con foco (YouTube no se pausa al bloquear),
    /// - reanudación automática si iOS pausa el vídeo al bloquear la pantalla,
    /// - captura de siguiente/anterior.
    static let core = #"""
    (function () {
      try {
        Object.defineProperty(document, 'hidden', { get: function () { return false; }, configurable: true });
        Object.defineProperty(document, 'webkitHidden', { get: function () { return false; }, configurable: true });
        Object.defineProperty(document, 'visibilityState', { get: function () { return 'visible'; }, configurable: true });
        Object.defineProperty(document, 'webkitVisibilityState', { get: function () { return 'visible'; }, configurable: true });
        document.hasFocus = function () { return true; };
      } catch (e) {}
      function block(e) {
        // "blur" solo se bloquea para la ventana/documento, no para campos de texto.
        if (e.type === 'blur' && e.target !== window && e.target !== document) return;
        e.stopImmediatePropagation();
      }
      ['visibilitychange', 'webkitvisibilitychange', 'blur'].forEach(function (ev) {
        window.addEventListener(ev, block, true);
        document.addEventListener(ev, block, true);
      });

      // Reanudación tras bloqueo / segundo plano (misma técnica que Brave).
      var lastGesture = 0;
      ['touchstart', 'pointerdown', 'mousedown', 'keydown', 'click'].forEach(function (ev) {
        document.addEventListener(ev, function () { lastGesture = Date.now(); }, true);
      });
      document.addEventListener('pause', function (e) {
        var v = e.target;
        if (!v || v.tagName !== 'VIDEO' || v.ended) return;
        if (!window.__mpBackground) return;
        var now = Date.now();
        if (now - lastGesture < 1500) return;
        if (window.__mpUserPause && now - window.__mpUserPause < 3000) return;
        setTimeout(function () {
          if (v.paused && !v.ended) { var p = v.play(); if (p && p.catch) p.catch(function () {}); }
        }, 60);
      }, true);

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
      try {
        if (navigator.mediaSession && navigator.mediaSession.setActionHandler) {
          var orig = navigator.mediaSession.setActionHandler.bind(navigator.mediaSession);
          navigator.mediaSession.setActionHandler = function (action, handler) {
            handlers[action] = handler;
            try { return orig(action, handler); } catch (e) {}
          };
        }
      } catch (e) {}
    })();
    """#

    /// Bloqueo fuerte (activado por defecto): elimina los anuncios de los datos del reproductor
    /// antes de que YouTube los lea, en todas las vías por las que llegan (como uBlock Origin).
    static let aggressivePrune = #"""
    (function () {
      var AD_KEYS = ['adPlacements', 'adSlots', 'playerAds', 'adBreakHeartbeatParams', 'adBreakParams'];
      function stats() { return window.__mpStats || (window.__mpStats = { pruned: 0, skipped: 0 }); }

      function prune(o, depth) {
        try {
          depth = depth || 0;
          if (!o || typeof o !== 'object' || depth > 5) return o;
          if (Array.isArray(o)) { for (var i = 0; i < o.length; i++) prune(o[i], depth + 1); return o; }
          var removed = false;
          for (var j = 0; j < AD_KEYS.length; j++) {
            if (Object.prototype.hasOwnProperty.call(o, AD_KEYS[j])) { delete o[AD_KEYS[j]]; removed = true; }
          }
          if (removed) stats().pruned++;
          if (o.playerResponse) prune(o.playerResponse, depth + 1);
          if (o.response) prune(o.response, depth + 1);
        } catch (e) {}
        return o;
      }
      function hasAds(s) {
        return typeof s === 'string' &&
          (s.indexOf('"adPlacements"') !== -1 || s.indexOf('"playerAds"') !== -1 || s.indexOf('"adSlots"') !== -1);
      }

      var origParse = JSON.parse;
      function pruneText(s) {
        if (!hasAds(s)) return s;
        try { return JSON.stringify(prune(origParse(s))); } catch (e) { return s; }
      }

      // 1) JSON.parse
      JSON.parse = function (text) {
        var r = origParse.apply(this, arguments);
        return hasAds(text) ? prune(r) : r;
      };

      // 2) fetch: Response.json() y Response.text()
      try {
        var RP = Response.prototype, origJson = RP.json, origText = RP.text;
        RP.json = function () { return origJson.apply(this, arguments).then(function (o) { return prune(o); }); };
        RP.text = function () { return origText.apply(this, arguments).then(pruneText); };
      } catch (e) {}

      // 3) XMLHttpRequest
      try {
        var XP = XMLHttpRequest.prototype;
        var rtDesc = Object.getOwnPropertyDescriptor(XP, 'responseText');
        var rDesc = Object.getOwnPropertyDescriptor(XP, 'response');
        if (rtDesc && rtDesc.get) {
          Object.defineProperty(XP, 'responseText', {
            configurable: true,
            get: function () {
              var raw = rtDesc.get.call(this);
              if (this.__mpSrc === raw) return this.__mpOut;
              this.__mpSrc = raw; this.__mpOut = pruneText(raw);
              return this.__mpOut;
            }
          });
        }
        if (rDesc && rDesc.get) {
          Object.defineProperty(XP, 'response', {
            configurable: true,
            get: function () {
              var v = rDesc.get.call(this);
              if (typeof v === 'string') {
                if (this.__mpRSrc === v) return this.__mpROut;
                this.__mpRSrc = v; this.__mpROut = pruneText(v);
                return this.__mpROut;
              }
              if (v && typeof v === 'object' && !(v instanceof ArrayBuffer) && !(v instanceof Blob)) return prune(v);
              return v;
            }
          });
        }
      } catch (e) {}

      // 4) Datos iniciales incrustados en la página
      ['ytInitialPlayerResponse', 'playerResponse'].forEach(function (name) {
        var val;
        try {
          Object.defineProperty(window, name, {
            configurable: true,
            get: function () { return val; },
            set: function (v) { val = prune(v); }
          });
        } catch (e) {}
      });
    })();
    """#

    /// Con la página cargada: salta anuncios residuales, quita avisos anti-bloqueador
    /// y reporta el estado a Swift.
    static let documentEnd = #"""
    (function () {
      if (window.__mpInstalled) return;
      window.__mpInstalled = true;
      window.__mpStats = window.__mpStats || { pruned: 0, skipped: 0 };

      function post(m) { try { window.webkit.messageHandlers.mp.postMessage(m); } catch (e) {} }
      function video() { return document.querySelector('video'); }

      var inAd = false;
      function handleAds() {
        if (window.__mpBlock === false) return false;
        var v = video();
        var p = document.querySelector('#movie_player, .html5-video-player');
        var ad = !!(p && (p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting')));
        if (ad && !inAd) { inAd = true; window.__mpStats.skipped++; }
        if (!ad) inAd = false;

        if (v && ad) {
          if (!v.__mpAd) { v.__mpAd = true; v.__mpWasMuted = v.muted; v.__mpRate = v.playbackRate || 1; }
          v.muted = true;
          try { v.playbackRate = 16; } catch (e) {}
          if (isFinite(v.duration) && v.duration > 0 && v.currentTime < v.duration - 0.1) {
            v.currentTime = v.duration - 0.05;
          }
          if (v.paused) { var pp = v.play(); if (pp && pp.catch) pp.catch(function () {}); }
        } else if (v && v.__mpAd) {
          v.__mpAd = false;
          v.muted = !!v.__mpWasMuted;
          try { v.playbackRate = v.__mpRate || 1; } catch (e) {}
        }

        var skips = document.querySelectorAll(
          '.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button, ' +
          '.ytp-ad-skip-button-slot button, .ytp-ad-skip-button-container button, button[id^="skip-button"]');
        for (var i = 0; i < skips.length; i++) { try { skips[i].click(); } catch (e) {} }
        var close = document.querySelector('.ytp-ad-overlay-close-button');
        if (close) close.click();
        return ad;
      }

      function removeEnforcement() {
        var m = document.querySelector('ytd-enforcement-message-view-model, ytm-enforcement-message-view-model');
        if (!m) return;
        var dlg = m.closest('tp-yt-paper-dialog, ytm-dialog, bottom-sheet-container') || m;
        dlg.remove();
        var bd = document.querySelector('tp-yt-iron-overlay-backdrop');
        if (bd) bd.remove();
        var v = video();
        if (v && v.paused) { var p = v.play(); if (p && p.catch) p.catch(function () {}); }
      }

      // Aviso de cookies (UE): se rechazan automáticamente, como hace Brave.
      var consentTries = 0;
      function handleConsent() {
        if (consentTries > 60) return;
        consentTries++;
        var buttons = document.querySelectorAll('button, [role="button"]');
        for (var i = 0; i < buttons.length; i++) {
          var b = buttons[i];
          var label = ((b.getAttribute('aria-label') || '') + ' ' + (b.textContent || '')).toLowerCase();
          var rejectAll = /(rechazar todo|reject all|tout refuser|alle ablehnen|rifiuta tutto|rejeitar tudo|recusar tudo|alles afwijzen)/.test(label);
          var rejectCookies = label.indexOf('cookies') !== -1 && /(rechazar|reject|refuser|ablehnen|rifiuta|rejeitar|recusar)/.test(label);
          if ((rejectAll || rejectCookies) && b.offsetParent !== null) {
            b.click();
            consentTries = 1000;
            return;
          }
        }
      }

      function playerVideoId() {
        var p = document.getElementById('movie_player');
        try { if (p && p.getVideoData) { var d = p.getVideoData(); if (d && d.video_id) return d.video_id; } } catch (e) {}
        return '';
      }

      function playerError() {
        var e = document.querySelector('.ytp-error-content-wrap-reason, .ytp-error-content-wrap, ytm-player-error-message-renderer');
        if (!e || e.offsetParent === null) return '';
        return (e.textContent || '').replace(/\s+/g, ' ').trim().slice(0, 180);
      }

      var lastAd = false;
      function tick() {
        try { lastAd = handleAds(); } catch (e) {}
        try { if (window.__mpBlock !== false) removeEnforcement(); } catch (e) {}
      }

      function report() {
        var v = video();
        var md = navigator.mediaSession && navigator.mediaSession.metadata;
        var art = '';
        if (md && md.artwork && md.artwork.length) art = md.artwork[md.artwork.length - 1].src;
        var s = window.__mpStats || { pruned: 0, skipped: 0 };
        post({
          title: (md && md.title) || document.title.replace(/ - YouTube( Music)?$/, ''),
          artist: (md && md.artist) || '',
          artwork: art,
          currentTime: v ? (v.currentTime || 0) : 0,
          duration: v && isFinite(v.duration) ? v.duration : 0,
          paused: v ? v.paused : true,
          ended: v ? !!v.ended : false,
          vid: playerVideoId(),
          error: playerError(),
          ad: lastAd,
          blocked: (s.pruned || 0) + (s.skipped || 0)
        });
      }

      setInterval(tick, 250);
      setInterval(report, 500);
      setInterval(handleConsent, 1000);
      handleConsent();
      document.addEventListener('play', function () { tick(); report(); }, true);
      document.addEventListener('pause', report, true);
      document.addEventListener('ended', function () { tick(); report(); }, true);
    })();
    """#
}
