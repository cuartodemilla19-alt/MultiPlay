import Foundation

/// JavaScript que se inyecta en las páginas de YouTube.
enum YouTubeScripts {

    /// Indica a los scripts si el bloqueo de anuncios está activo e inicializa el contador.
    static func flag(blocking: Bool, hold: Bool, autostart: Bool = false) -> String {
        "window.__mpBlock = \(blocking ? "true" : "false"); window.__mpHold = \(hold ? "true" : "false");" +
        " window.__mpAutoStart = \(autostart ? "true" : "false");" +
        " window.__mpStats = { pruned: 0, skipped: 0 }; window.__mpLastGesture = 0;"
    }

    /// Reanuda el vídeo si se pausó sin que lo pidiera el usuario (lo usa Swift al pasar a segundo plano).
    static let resumeIfPaused = """
    (function () {
      var v = document.querySelector('video');
      if (!v || !v.paused || v.ended) return;
      if (window.__mpWant === false || window.__mpInterrupted) return;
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
      ['touchstart', 'pointerdown', 'mousedown', 'keydown', 'click'].forEach(function (ev) {
        document.addEventListener(ev, function () {
          window.__mpLastGesture = Date.now();
          // Si el usuario toca la página, el reproductor precargado deja de estar en espera.
          if (window.__mpHold) {
            window.__mpHold = false;
            var hv = document.querySelector('video');
            if (hv) hv.muted = false;
          }
        }, true);
      });
      // window.__mpWant: lo que quiere la app (true = que suene, false = el usuario pausó).
      // Solo se reanuda lo que iOS pausa por su cuenta, nunca una pausa del usuario.
      function wantsPlay() { return window.__mpWant !== false && !window.__mpInterrupted; }
      document.addEventListener('play', function (e) {
        var v = e.target;
        if (!v || v.tagName !== 'VIDEO') return;
        if (!window.__mpBackground && !window.__mpHold) window.__mpWant = true;
      }, true);
      document.addEventListener('pause', function (e) {
        var v = e.target;
        if (!v || v.tagName !== 'VIDEO' || v.ended) return;
        var now = Date.now();
        var touched = now - (window.__mpLastGesture || 0) < 1500;
        if (!window.__mpBackground) {
          // Pausa tocada en la página: el usuario ya no quiere que suene.
          if (touched) window.__mpWant = false;
          return;
        }
        if (touched || !wantsPlay()) return;
        if (window.__mpUserPause && now - window.__mpUserPause < 3000) return;
        // Cambio de canción o salto en la barra: YouTube pausa un momento; no se reanuda la anterior.
        if (window.__mpSwitching && now - window.__mpSwitching < 6000) return;
        setTimeout(function () {
          if (v.paused && !v.ended && wantsPlay()) { var p = v.play(); if (p && p.catch) p.catch(function () {}); }
        }, 60);
      }, true);

      // Botones de la pantalla bloqueada / auriculares / CarPlay que iOS entrega a la página:
      // la pausa se marca como del usuario (no se reanuda sola) y la app decide qué hacer.
      // Con la pantalla bloqueada la app puede tardar en recibir el aviso (o iOS no deja arrancar
      // otra canción desde fuera de la página): Siguiente, Anterior y la barra se hacen aquí mismo,
      // dentro de la pulsación, y la app solo se pone al día. window.__mpQueue lo manda la app:
      // { app: true, next: {id, meta}, prev: {id, meta} } (canción de la app) o { app: false }.
      window.__mpQueue = null;
      window.__mpSwitching = 0;
      window.__mpLocalSeek = function (t) {
        window.__mpSwitching = Date.now();
        var p = document.getElementById('movie_player');
        var v = document.querySelector('video');
        if (p && p.seekTo) { p.seekTo(t, true); } else if (v) { v.currentTime = t; }
        try { if (v) window.__mpSetPosition(v); } catch (e) {}
      };
      window.__mpLocalLoad = function (it) {
        var p = document.getElementById('movie_player');
        if (!it || !it.id || !p || !p.loadVideoById || location.pathname !== '/watch') return false;
        window.__mpSwitching = Date.now();
        window.__mpWant = true;
        window.__mpHold = false;
        try { if (p.isMuted && p.isMuted()) p.unMute(); } catch (e) {}
        var v = document.querySelector('video');
        if (v) { v.muted = false; v.__mpWasMuted = false; }
        p.loadVideoById({ videoId: it.id, startSeconds: 0 });
        try { if (it.meta) window.__mpSetMeta(it.meta); } catch (e) {}
        return true;
      };
      window.__mpRemote = function (action, details) {
        var m = { remote: action, at: Date.now() };
        var q = window.__mpQueue;
        var rv = document.querySelector('video');
        try {
          if (action === 'pause' || action === 'stop') {
            window.__mpWant = false;
            window.__mpUserPause = Date.now();
            if (rv && !rv.paused) rv.pause();
          } else if (action === 'seekto' && details && typeof details.seekTime === 'number') {
            m.time = details.seekTime;
            window.__mpLocalSeek(details.seekTime);
            m.handled = 'seek';
          } else if ((action === 'nexttrack' || action === 'previoustrack') && q && q.app) {
            if (action === 'previoustrack' && (q.restart || (rv && rv.currentTime > 4))) {
              window.__mpLocalSeek(0);
              m.handled = 'restart';
            } else {
              var it = action === 'nexttrack' ? q.next : q.prev;
              if (window.__mpLocalLoad(it)) {
                m.handled = it.id;
                // La siguiente vez ya no vale la misma: la app manda la nueva cola al ponerse al día.
                window.__mpQueue = { app: true, restart: true };
              }
            }
          } else if ((action === 'nexttrack' || action === 'previoustrack') && q && q.app === false) {
            window.__mpSwitching = Date.now();
            if (window.__mpAction(action)) m.handled = 'page';
          }
        } catch (e) { m.failed = String(e); }
        try { window.webkit.messageHandlers.mp.postMessage(m); } catch (e) {}
      };
      var owned = ['play', 'pause', 'stop', 'nexttrack', 'previoustrack', 'seekto'];
      var blocked = ['seekforward', 'seekbackward'];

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
      window.__mpClaimControls = function () {};
      window.__mpSetMeta = function () {};
      window.__mpSetPosition = function () {};
      window.__mpMSInfo = 'none';
      try {
        var ms = navigator.mediaSession;
        if (ms && ms.setActionHandler) {
          var orig = ms.setActionHandler.bind(ms);
          var claimed = {};
          // Controles del sistema (pantalla bloqueada, CarPlay…): siempre los de la app.
          // Sin botones de ±10 s: iOS los pondría en lugar de Siguiente/Anterior.
          window.__mpClaimControls = function () {
            owned.forEach(function (a) {
              try { orig(a, claimed[a] || (claimed[a] = function (d) { window.__mpRemote(a, d); })); } catch (e) {}
            });
            blocked.forEach(function (a) { try { orig(a, null); } catch (e) {} });
          };
          window.__mpClaimControls();
          // Los de YouTube se guardan (siguiente/anterior en la pestaña YouTube los usa).
          ms.setActionHandler = function (action, handler) {
            handlers[action] = handler;
            if (owned.indexOf(action) >= 0 || blocked.indexOf(action) >= 0) return;
            try { return orig(action, handler); } catch (e) {}
          };

          // Título, artista y carátula de la app (no los del vídeo) mientras suena una canción de la app.
          var proto = Object.getPrototypeOf(ms);
          var desc = proto && Object.getOwnPropertyDescriptor(proto, 'metadata');
          if (desc && desc.set && desc.get) {
            Object.defineProperty(ms, 'metadata', {
              configurable: true,
              get: function () { return desc.get.call(ms); },
              set: function (v) { if (!window.__mpMeta) desc.set.call(ms, v); }
            });
          }
          window.__mpSetMeta = function (m) {
            window.__mpMeta = m || null;
            if (!m || !window.MediaMetadata || !desc || !desc.set) return;
            try {
              desc.set.call(ms, new MediaMetadata({
                title: m.title || '', artist: m.artist || '', album: m.album || '',
                artwork: m.artwork ? [{ src: m.artwork, sizes: '512x512' }] : []
              }));
            } catch (e) {}
          };
          // Barra de progreso de la pantalla bloqueada.
          window.__mpSetPosition = function (v) {
            try {
              if (!v || !isFinite(v.duration) || v.duration <= 0) return;
              if (ms.setPositionState) {
                ms.setPositionState({ duration: v.duration, playbackRate: v.playbackRate || 1,
                                      position: Math.min(Math.max(0, v.currentTime || 0), v.duration) });
              }
              ms.playbackState = v.paused ? 'paused' : 'playing';
            } catch (e) {}
          };
          window.__mpMSInfo = 'ok' + (ms.setPositionState ? '+pos' : '') + (window.MediaMetadata ? '+meta' : '');
        }
      } catch (e) { window.__mpMSInfo = 'error: ' + e; }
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

      // Arranque rápido: la canción pedida en la app se pone en cuanto existe el vídeo,
      // sin esperar a que termine de cargar toda la página (imágenes, recomendaciones…).
      (function fastStart() {
        if (!window.__mpAutoStart || window.__mpHold || location.pathname !== '/watch') return;
        var t0 = Date.now(), sawVideo = false, tries = 0;
        post({ stage: 'dom' });
        var timer = setInterval(function () {
          if (window.__mpHold || window.__mpWant === false || Date.now() - t0 > 20000) { clearInterval(timer); return; }
          var v = video();
          if (!v) return;
          if (!sawVideo) { sawVideo = true; post({ stage: 'video' }); }
          if (!v.paused && v.currentTime > 0.05) {
            post({ stage: 'sonando', tries: tries });
            clearInterval(timer);
            return;
          }
          if (v.paused && !v.ended) {
            tries++;
            var p = document.getElementById('movie_player');
            try { if (p && p.playVideo) p.playVideo(); } catch (e) {}
            var r = v.play(); if (r && r.catch) r.catch(function () {});
          }
        }, 250);
      })();

      var inAd = false;
      function handleAds() {
        if (window.__mpBlock === false) return false;
        var v = video();
        var p = document.querySelector('#movie_player, .html5-video-player');
        var ad = !!(p && (p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting')));
        if (ad && !inAd) { inAd = true; window.__mpStats.skipped++; }
        if (!ad) inAd = false;

        if (v && ad) {
          if (!v.__mpAd) { v.__mpAd = true; v.__mpWasMuted = v.muted && !window.__mpHold; v.__mpRate = v.playbackRate || 1; }
          v.muted = true;
          try { v.playbackRate = 16; } catch (e) {}
          if (isFinite(v.duration) && v.duration > 0 && v.currentTime < v.duration - 0.1) {
            v.currentTime = v.duration - 0.05;
          }
          // En espera (otra fuente suena) no se reanuda: solo se deja pasar el anuncio en silencio.
          if (v.paused && !window.__mpHold) { var pp = v.play(); if (pp && pp.catch) pp.catch(function () {}); }
        } else if (v && v.__mpAd) {
          v.__mpAd = false;
          v.muted = !!v.__mpWasMuted || !!window.__mpHold;
          try { v.playbackRate = v.__mpRate || 1; } catch (e) {}
        }

        // Los botones de saltar solo se buscan durante un anuncio (buscar en toda la página cuesta).
        if (ad) {
          var skips = document.querySelectorAll(
            '.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button, ' +
            '.ytp-ad-skip-button-slot button, .ytp-ad-skip-button-container button, button[id^="skip-button"]');
          for (var i = 0; i < skips.length; i++) { try { skips[i].click(); } catch (e) {} }
        }
        if (p && p.classList.contains('ytp-ad-overlay-open')) {
          var close = document.querySelector('.ytp-ad-overlay-close-button');
          if (close) close.click();
        }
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
        if (v && v.paused && !window.__mpHold) { var p = v.play(); if (p && p.catch) p.catch(function () {}); }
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

      // "Inicia sesión para confirmar que no eres un bot": YouTube no deja reproducir sin cuenta.
      var botRe = /not a bot|no eres un (ro)?bot|confirm you.re not|confirmar que no eres/i;
      function playerError() {
        var e = document.querySelector('.ytp-error-content-wrap-reason, .ytp-error-content-wrap, .ytp-error, ytm-player-error-message-renderer, .player-error-message');
        var text = e ? (e.textContent || '').replace(/\s+/g, ' ').trim().slice(0, 180) : '';
        if (text && (e.getClientRects().length > 0 || botRe.test(text))) return text;
        // A veces el aviso no está en el reproductor sino en la página.
        var body = document.body ? (document.body.innerText || '').slice(0, 4000) : '';
        var m = body.match(/[^.\n]*(not a bot|no eres un (ro)?bot)[^.\n]*/i);
        if (m) return m[0].replace(/\s+/g, ' ').trim().slice(0, 180);
        return '';
      }

      // Reproductor precargado: si arranca solo, se pausa y se silencia.
      function holdCheck(e) {
        var v = e.target;
        if (!v || v.tagName !== 'VIDEO' || !window.__mpHold) return;
        if (Date.now() - (window.__mpLastGesture || 0) < 1500) return;
        v.muted = true;
        try { v.pause(); } catch (x) {}
        var p = document.getElementById('movie_player');
        if (p && p.pauseVideo) { try { p.pauseVideo(); } catch (x) {} }
      }
      document.addEventListener('play', holdCheck, true);
      document.addEventListener('playing', holdCheck, true);

      // Modo vídeo: solo el reproductor, ocupando todo el espacio.
      try {
        var css = document.createElement('style');
        css.textContent =
          'html.mp-video,html.mp-video body{background:#000!important;overflow:hidden!important}' +
          'html.mp-video #player-container-id,html.mp-video .player-container{position:fixed!important;top:0!important;left:0!important;' +
          'width:100vw!important;height:100vh!important;max-height:none!important;z-index:2147483646!important;background:#000!important;margin:0!important;padding:0!important}' +
          'html.mp-video #player,html.mp-video #movie_player,html.mp-video .html5-video-player,html.mp-video .html5-video-container{' +
          'width:100vw!important;height:100vh!important;max-height:none!important;top:0!important;left:0!important}' +
          'html.mp-video video{width:100vw!important;height:100vh!important;left:0!important;top:0!important;object-fit:contain!important}' +
          'html.mp-video ytm-mobile-topbar-renderer,html.mp-video ytm-pivot-bar-renderer,html.mp-video header{display:none!important}' +
          // Modo Canción (como YouTube Music): la carátula TAPA el vídeo. El vídeo no se oculta ni se
          // vuelve transparente: iOS puede no dejar sonar un vídeo que considera invisible.
          'html.mp-audio:not(.mp-video) #movie_player::before{content:"";position:absolute;left:0;top:0;right:0;bottom:0;' +
          'background:#05060a var(--mp-art,none) center/cover no-repeat;z-index:59;pointer-events:none}' +
          'html.mp-audio:not(.mp-video) #movie_player::after{content:"\\266A  Solo audio";position:absolute;left:10px;bottom:10px;' +
          'padding:4px 10px;border-radius:12px;background:rgba(0,0,0,.6);color:#7ef3ff;font:600 12px -apple-system,sans-serif;' +
          'pointer-events:none;z-index:60}';
        (document.head || document.documentElement).appendChild(css);
      } catch (e) {}

      function updateAudioArt() {
        if (!document.documentElement.classList.contains('mp-audio')) return;
        var id = playerVideoId();
        if (!id || id === window.__mpAudioArtFor) return;
        window.__mpAudioArtFor = id;
        document.documentElement.style.setProperty('--mp-art', "url('https://i.ytimg.com/vi/" + id + "/hqdefault.jpg')");
      }
      window.__mpAudioOnly = function (on) {
        document.documentElement.classList.toggle('mp-audio', !!on);
        window.__mpAudioArtFor = '';
        try { updateAudioArt(); } catch (e) {}
        return !!on;
      };

      // Ecualizador experimental con Web Audio (10 bandas, como el nativo).
      var eq = null;
      window.__mpEQ = function (cfg) {
        try {
          var v = video();
          if (!v) return 'novideo';
          if (!cfg && (!eq || eq.video !== v)) return 'off';
          if (!eq || eq.video !== v) {
            var AC = window.AudioContext || window.webkitAudioContext;
            if (!AC) return 'noaudio';
            var ctx = (eq && eq.ctx) || new AC();
            var src = ctx.createMediaElementSource(v);
            var pre = ctx.createGain();
            var freqs = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];
            var filters = freqs.map(function (f, i) {
              var b = ctx.createBiquadFilter();
              b.type = i === 0 ? 'lowshelf' : (i === 9 ? 'highshelf' : 'peaking');
              b.frequency.value = f;
              b.Q.value = 1.41;
              return b;
            });
            var an = ctx.createAnalyser();
            an.fftSize = 512;
            src.connect(pre);
            var node = pre;
            filters.forEach(function (b) { node.connect(b); node = b; });
            node.connect(an);
            an.connect(ctx.destination);
            eq = { ctx: ctx, video: v, pre: pre, filters: filters, an: an, buf: new Float32Array(512), quiet: 0 };
          }
          var g = cfg ? cfg.gains : [];
          eq.filters.forEach(function (b, i) { b.gain.value = g[i] || 0; });
          eq.pre.gain.value = cfg ? Math.pow(10, (cfg.pre || 0) / 20) : 1;
          if (eq.ctx.state === 'suspended') eq.ctx.resume();
          return 'ok';
        } catch (e) { return 'error: ' + e; }
      };
      // Si el ecualizador deja el vídeo mudo (algunos vídeos no lo permiten), se avisa a la app.
      function eqSilent() {
        if (!eq) return false;
        var v = video();
        if (!v || v !== eq.video || v.paused || v.muted || v.currentTime < 2) { eq.quiet = 0; return false; }
        if (eq.ctx.state === 'suspended') { try { eq.ctx.resume(); } catch (e) {} }
        eq.an.getFloatTimeDomainData(eq.buf);
        var peak = 0;
        for (var i = 0; i < eq.buf.length; i++) { var a = Math.abs(eq.buf[i]); if (a > peak) peak = a; }
        eq.quiet = peak < 0.00001 ? eq.quiet + 1 : 0;
        return eq.quiet >= 10;
      }

      // Ritmo adaptable: rápido solo si hay vídeo sonando o un anuncio; en reposo, casi nada.
      var lastAd = false, tickCount = 0;
      function tick() {
        tickCount++;
        var v = video();
        var busy = lastAd || (v && !v.paused);
        if (!busy && tickCount % 4 !== 0) return;
        try { lastAd = handleAds(); } catch (e) {}
        if (tickCount % 4 === 0) { try { if (window.__mpBlock !== false) removeEnforcement(); } catch (e) {} }
        // Controles de la pantalla bloqueada: se reclaman cada segundo (YouTube puede quitarlos) y
        // se mantiene la posición para que la barra se pueda arrastrar.
        if (tickCount % 4 === 0) { try { window.__mpClaimControls(); if (v && !lastAd) window.__mpSetPosition(v); } catch (e) {} }
        if (tickCount % 4 === 0) { try { updateAudioArt(); } catch (e) {} }
      }

      // Solo se manda un informe a la app si algo cambió; mientras suena, dos por segundo
      // (para la barra de progreso); en pausa, uno cada 5 s como señal de vida.
      var lastKey = '', lastPost = 0, idleReports = 0;
      function report(force) {
        var v = video();
        // En reposo (nada sonando ni anuncios) se revisa cada 2 s en vez de cada 0,5 s: menos batería.
        // Reproducir, pausar y acabar avisan al momento por sus propios eventos.
        if (force !== true && (!v || v.paused) && !lastAd && (++idleReports % 4 !== 0)) return;
        var md = navigator.mediaSession && navigator.mediaSession.metadata;
        var art = '';
        if (md && md.artwork && md.artwork.length) art = md.artwork[md.artwork.length - 1].src;
        var s = window.__mpStats || { pruned: 0, skipped: 0 };
        var silent = false;
        try { silent = eqSilent(); } catch (e) {}
        var m = {
          title: (md && md.title) || document.title.replace(/ - YouTube( Music)?$/, ''),
          artist: (md && md.artist) || '',
          artwork: art,
          currentTime: v ? (v.currentTime || 0) : 0,
          duration: v && isFinite(v.duration) ? v.duration : 0,
          paused: v ? v.paused : true,
          // "Sin pausa" pero sin datos y en 0:00: no suena de verdad (p. ej. aviso de YouTube).
          stalled: v ? (!v.paused && v.readyState < 3 && !(v.currentTime > 0.05)) : false,
          ended: v ? !!v.ended : false,
          muted: v ? !!v.muted : false,
          vid: playerVideoId(),
          error: playerError(),
          ad: lastAd,
          hold: !!window.__mpHold,
          gesture: Date.now() - (window.__mpLastGesture || 0) < 10000,
          gestureAt: window.__mpLastGesture || 0,
          eqSilent: silent,
          blocked: (s.pruned || 0) + (s.skipped || 0)
        };
        var key = [m.title, m.artist, m.artwork, Math.round(m.duration), m.paused, m.stalled, m.ended, m.muted, m.vid,
                   m.error, m.ad, m.hold, m.gestureAt, m.eqSilent, m.blocked].join('|');
        var now = Date.now();
        if (force !== true && key === lastKey && m.paused && !m.ad && now - lastPost < 5000) return;
        lastKey = key;
        lastPost = now;
        post(m);
      }

      setInterval(tick, 250);
      setInterval(report, 500);
      var consentTimer = setInterval(function () {
        handleConsent();
        if (consentTries >= 30) clearInterval(consentTimer);
      }, 1000);
      handleConsent();
      document.addEventListener('play', function () { tick(); report(true); }, true);
      document.addEventListener('pause', function () { report(true); }, true);
      document.addEventListener('ended', function () { tick(); report(true); }, true);
    })();
    """#
}
