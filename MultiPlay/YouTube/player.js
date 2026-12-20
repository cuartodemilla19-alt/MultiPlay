/*
 * Prisma — control del reproductor oficial de YouTube.
 *
 * La app carga player.html, que contiene el reproductor integrado de YouTube en modo de privacidad
 * (youtube-nocookie.com). Este archivo se inyecta en ese reproductor antes que el código de YouTube.
 * La app nunca descarga ni extrae el audio: solo controla el reproductor oficial.
 *
 * Probado contra YouTube real (diciembre 2026): con el reproductor integrado no se pide ningún anuncio
 * (20 de 20 canciones sin anuncios, unos 2 s por canción). Si algún día apareciera uno, se silencia,
 * se acelera y se salta. No se tocan los datos de YouTube: borrar anuncios de sus respuestas hace que
 * YouTube deje de reproducir.
 *
 * Qué hace:
 *   1. Lleva la cola de canciones dentro del reproductor, para pasar a la siguiente al instante
 *      aunque el móvil esté bloqueado.
 *   2. Mantiene la música sonando al bloquear el móvil o salir de la app (y respeta tus pausas).
 *   3. Controles de la pantalla bloqueada: play/pausa, anterior, siguiente y barra de tiempo.
 *   4. Informa a la app: canción, tiempo, duración, errores.
 *
 * Mensajes a la app: window.webkit.messageHandlers.prisma.postMessage({ev: ...}).
 * Órdenes de la app: llegan por player.html con postMessage({prisma: 'orden', args: [...]}).
 */
(function () {
  var host = location.hostname;
  var isYouTube = /(^|\.)youtube(-nocookie)?\.com$/.test(host);
  if (!isYouTube || window.__prisma) return;

  function post(m) {
    try { window.webkit.messageHandlers.prisma.postMessage(m); } catch (e) {}
  }
  function now() { return Date.now(); }

  // ---------------------------------------------------------------- Aviso de cookies
  // Si YouTube pidiera consentimiento, se rechaza todo lo que no es esencial.
  if (host.indexOf('consent.') === 0) {
    var tries = 0;
    var consent = setInterval(function () {
      tries++;
      var buttons = document.querySelectorAll('button, input[type=submit]');
      for (var i = 0; i < buttons.length; i++) {
        var b = buttons[i];
        var label = ((b.getAttribute('aria-label') || '') + ' ' + (b.innerText || b.value || '')).toLowerCase();
        if (/rechazar|reject|ablehnen|refuser|rifiuta|rejeitar|weiger/.test(label)) { b.click(); clearInterval(consent); post({ ev: 'consent' }); return; }
      }
      if (tries > 40) clearInterval(consent);
    }, 250);
    return;
  }

  var S = {
    want: false,        // la app (o la pantalla bloqueada) quiere música sonando
    hold: false,        // llamada, Siri u otra app usando el audio: no reanudar
    queue: [],          // [{id, title, artist, album, artwork}]
    index: -1,
    current: null,      // id de la canción pedida
    loadAt: 0,
    reloadAt: 0,        // último empujón que recargó la canción
    nudges: 0,          // empujones dados a la canción que no arranca
    startedAt: 0,
    stallPosted: false,
    endedFor: null,
    errorFor: null,
    repeat: 'off',      // off | all | one
    rate: 1,
    bg: false,          // la app está en segundo plano / pantalla bloqueada
    bgAt: 0,
    selfPauseAt: 0,
    adStart: 0,
    adMuted: false,
    lastPost: '',
    audioOnly: true,    // sin pista de vídeo (sigue sonando en segundo plano)
    quality: 'datos',   // datos | auto | alta
    stopAfter: false    // temporizador: parar al acabar esta canción
  };

  function player() { return document.getElementById('movie_player'); }
  function vid() { var p = player(); return (p && p.querySelector('video')) || document.querySelector('video'); }
  function apiReady() { var p = player(); return !!(p && p.loadVideoById && p.getPlayerState); }
  function adShowing() {
    var p = player();
    return !!(p && p.classList && (p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting')));
  }
  function tryPlay(v) {
    if (!v) return;
    try { var r = v.play(); if (r && r.catch) r.catch(function () {}); } catch (e) {}
  }

  // ---------------------------------------------------------------- 1. Siempre «visible»
  // YouTube y WebKit pausan si creen que nadie mira: la página dice que siempre está a la vista.
  // (Se guarda la visibilidad real: sirve para saber que iOS acaba de mandar la app al fondo.)
  function realVisibility() {
    try {
      var d = Object.getOwnPropertyDescriptor(Document.prototype, 'visibilityState');
      return d && d.get ? d.get.call(document) : 'visible';
    } catch (e) { return 'visible'; }
  }
  var lastRealVisibility = realVisibility(), hiddenAt = 0;
  // Última vez que la página estaba a la vista de verdad. Con el móvil ya bloqueado la página sigue
  // oculta: una pausa entonces es tuya (pantalla bloqueada), no de iOS.
  var lastVisibleAt = lastRealVisibility === 'visible' ? now() : 0;
  setInterval(function () { if (realVisibility() === 'visible') lastVisibleAt = now(); }, 300);
  try {
    Object.defineProperty(document, 'hidden', { configurable: true, get: function () { return false; } });
    Object.defineProperty(document, 'webkitHidden', { configurable: true, get: function () { return false; } });
    Object.defineProperty(document, 'visibilityState', { configurable: true, get: function () { return 'visible'; } });
  } catch (e) {}
  ['visibilitychange', 'webkitvisibilitychange'].forEach(function (t) {
    document.addEventListener(t, function (e) {
      e.stopImmediatePropagation();
      var state = realVisibility();
      if (state !== 'visible' && lastRealVisibility === 'visible') hiddenAt = now();
      if (state === 'visible') lastVisibleAt = now();
      lastRealVisibility = state;
    }, true);
  });

  /** ¿iOS acaba de mandar la app al fondo o bloquear el móvil? */
  function leavingNow() {
    // Solo en los primeros segundos tras ocultarse: después, las pausas son tuyas.
    var justHidden = realVisibility() !== 'visible' && lastVisibleAt > 0 && now() - lastVisibleAt < 6000;
    return justHidden || now() - hiddenAt < 6000 || (S.bg && now() - S.bgAt < 6000);
  }

  // Solo audio: sin la pista de vídeo, iOS trata la canción como audio y no la corta al salir
  // de la app ni al bloquear (a los vídeos sí). Además gasta menos batería.
  function audioOnly(v) {
    var vt = v && v.videoTracks;
    if (!vt) return;
    for (var i = 0; i < vt.length; i++) {
      var want = !S.audioOnly && i === 0;
      if (vt[i].selected !== want) { try { vt[i].selected = want; } catch (e) {} }
    }
  }
  ['loadedmetadata', 'playing'].forEach(function (t) {
    document.addEventListener(t, function (e) { if (e.target instanceof HTMLMediaElement) audioOnly(e.target); }, true);
  });

  // ---------------------------------------------------------------- 2. Anuncios (por si apareciera alguno)
  var SKIP = '.ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-ad-skip-button-container button, button[class*="skip-ad"], button[class*="ad-skip"]';
  function neutralizeAd() {
    var v = vid();
    if (adShowing()) {
      if (!S.adStart) { S.adStart = now(); post({ ev: 'adStart', id: S.current }); }
      var skip = document.querySelector(SKIP);
      if (skip) { try { skip.click(); } catch (e) {} }
      if (v) {
        if (!v.muted) { v.muted = true; S.adMuted = true; }
        try { if (v.playbackRate !== 16) v.playbackRate = 16; } catch (e) {}
        if (v.paused && S.want) tryPlay(v);
      }
    } else {
      if (S.adStart) { post({ ev: 'ad', id: S.current, ms: now() - S.adStart }); S.adStart = 0; }
      if (v && S.adMuted) { v.muted = false; S.adMuted = false; }
      if (v && v.playbackRate !== S.rate) { try { v.playbackRate = S.rate; } catch (e) {} }
    }
  }

  // ---------------------------------------------------------------- 3. Cola y control
  var nativeMetadataSet = null;
  function setMetadata(item) {
    try {
      if (!item || !navigator.mediaSession || !window.MediaMetadata) return;
      var art = item.artwork ? [{ src: item.artwork, sizes: '544x544', type: 'image/jpeg' }] : [];
      var m = new MediaMetadata({ title: item.title || '', artist: item.artist || '', album: item.album || '', artwork: art });
      if (nativeMetadataSet) nativeMetadataSet.call(navigator.mediaSession, m); else navigator.mediaSession.metadata = m;
    } catch (e) {}
  }

  function quality() {
    var p = player();
    if (!p || !p.setPlaybackQualityRange || S.quality === 'auto') return;
    try {
      if (S.quality === 'alta') p.setPlaybackQualityRange('hd720', 'hd1080');
      else p.setPlaybackQualityRange('tiny', 'small');
    } catch (e) {}
  }

  function begin(item, index) {
    S.index = index;
    S.current = item.id;
    S.loadAt = now();
    S.reloadAt = 0;
    S.nudges = 0;
    S.startedAt = 0;
    S.stallPosted = false;
    S.endedFor = null;
    S.errorFor = null;
    S.want = true;
    setMetadata(item);
    post({ ev: 'track', id: item.id, index: index });
  }

  function load(index, start) {
    var item = S.queue[index];
    if (!item) return false;
    begin(item, index);
    var p = player();
    if (!apiReady()) { post({ ev: 'stall', id: item.id, reason: 'sin reproductor' }); return false; }
    try {
      p.loadVideoById({ videoId: item.id, startSeconds: start || 0 });
      quality();
      if (p.unMute) p.unMute();
      if (p.setVolume) p.setVolume(S.duck == null ? 100 : S.duck);
    } catch (e) {
      post({ ev: 'error', id: item.id, reason: 'load: ' + e });
      return false;
    }
    return true;
  }

  function next(auto) {
    if (auto && S.repeat === 'one') {
      seek(0); play();
      setTimeout(function () { S.endedFor = null; }, 1500);   // para que vuelva a repetirse al acabar
      return true;
    }
    if (S.index + 1 < S.queue.length) return load(S.index + 1, 0);
    if (S.repeat === 'all' && S.queue.length) return load(0, 0);
    if (auto) { S.want = false; }
    post({ ev: 'queueEnd', id: S.current, auto: !!auto });
    return false;
  }

  function previous() {
    var v = vid();
    if ((v && v.currentTime > 3) || S.index <= 0) { seek(0); play(); return; }
    load(S.index - 1, 0);
  }

  function seek(t) {
    var p = player();
    if (p && p.seekTo) p.seekTo(Math.max(0, t), true); else { var v = vid(); if (v) v.currentTime = t; }
  }

  function play() {
    S.want = true;
    var p = player();
    if (p && p.playVideo) { try { p.playVideo(); } catch (e) {} }
    tryPlay(vid());
  }

  function pause() {
    S.want = false;
    S.selfPauseAt = now();
    var p = player();
    if (p && p.pauseVideo) { try { p.pauseVideo(); } catch (e) {} }
    var v = vid(); if (v && !v.paused) v.pause();
  }

  // Al acabar una canción se pasa a la siguiente aquí mismo (aunque la pantalla esté bloqueada).
  function onEnded() {
    if (adShowing() || !S.current || S.endedFor === S.current) return;
    S.endedFor = S.current;
    post({ ev: 'ended', id: S.current });
    if (S.stopAfter) {   // temporizador «al acabar la canción»
      S.stopAfter = false;
      S.want = false;
      post({ ev: 'sleepStop', id: S.current });
      return;
    }
    next(true);
  }
  document.addEventListener('ended', function (e) { if (e.target instanceof HTMLMediaElement) onEnded(); }, true);

  // ---------------------------------------------------------------- 4. Pausas que no pidió la app
  // iOS pausa el vídeo al salir de la app o bloquear el móvil: eso se deshace AL MOMENTO
  // (si se espera, iOS congela la página y ya no se puede). Se mira la visibilidad real de iOS,
  // no solo el aviso de la app, que puede llegar después de la pausa.
  // Las pausas tuyas (app, pantalla bloqueada, Centro de control) llegan por otro camino y se respetan.
  function resumeIfStillWanted(v, reason) {
    if (S.want && !S.hold && v.paused && !v.ended && !adShowing()) {
      tryPlay(v);
      var p = player();
      if (p && p.playVideo) { try { p.playVideo(); } catch (e) {} }
      post({ ev: 'autoResume', bg: S.bg, why: reason + ' (reintento)' });
    }
  }
  document.addEventListener('pause', function (e) {
    var v = e.target;
    if (!(v instanceof HTMLMediaElement) || v.ended || adShowing() || !S.want) return;
    if (now() - S.selfPauseAt < 1000) return;
    var justLeft = leavingNow();
    var loading = now() - Math.max(S.loadAt, S.reloadAt) < 4000;
    if (!S.hold && (justLeft || loading)) {
      audioOnly(v);
      tryPlay(v);   // en el mismo instante, antes de que iOS congele la página
      [80, 400, 1200, 2500].forEach(function (ms) {
        setTimeout(function () { resumeIfStillWanted(v, justLeft ? 'segundo plano' : 'carga'); }, ms);
      });
      post({ ev: 'autoResume', bg: justLeft, why: justLeft ? 'segundo plano' : 'carga' });
    } else {
      S.want = false;
      post({ ev: 'userPause' });
    }
  }, true);
  document.addEventListener('play', function (e) {
    if (!(e.target instanceof HTMLMediaElement) || adShowing()) return;
    if (!S.want && S.current) { S.want = true; post({ ev: 'userPlay' }); }
  }, true);

  // ---------------------------------------------------------------- 5. Pantalla bloqueada
  var remote = {
    play: function () { play(); post({ ev: 'remote', action: 'play' }); },
    pause: function () { pause(); post({ ev: 'remote', action: 'pause' }); },
    nexttrack: function () { next(false); post({ ev: 'remote', action: 'next' }); },
    previoustrack: function () { previous(); post({ ev: 'remote', action: 'previous' }); },
    seekto: function (d) { if (d && typeof d.seekTime === 'number') { seek(d.seekTime); post({ ev: 'remote', action: 'seek', t: d.seekTime }); } }
  };
  try {
    var desc = window.MediaSession && Object.getOwnPropertyDescriptor(MediaSession.prototype, 'metadata');
    if (desc && desc.set) {
      nativeMetadataSet = desc.set;
      // YouTube pone sus propios títulos: mientras haya cola, mandan los de la app.
      Object.defineProperty(navigator.mediaSession, 'metadata', {
        configurable: true,
        get: function () { return desc.get.call(this); },
        set: function (m) { if (S.index < 0) desc.set.call(this, m); else setMetadata(S.queue[S.index]); }
      });
    }
  } catch (e) {}
  try {
    var ms = navigator.mediaSession;
    if (ms && ms.setActionHandler) {
      var original = ms.setActionHandler.bind(ms);
      // YouTube no puede cambiar estos botones: siempre los de la app.
      ms.setActionHandler = function (action, handler) {
        if (Object.prototype.hasOwnProperty.call(remote, action)) return;
        try { original(action, handler); } catch (e) {}
      };
      Object.keys(remote).forEach(function (a) { try { original(a, remote[a]); } catch (e) {} });
      ['seekforward', 'seekbackward'].forEach(function (a) { try { original(a, null); } catch (e) {} });
    }
  } catch (e) {}

  // ---------------------------------------------------------------- 6. Estado para la app
  var readyPosted = false;
  function readyNow() {
    if (readyPosted || !apiReady()) return;
    readyPosted = true;
    quality();
    post({ ev: 'ready' });
    try { window.parent.postMessage({ prismaReady: true }, 'https://localhost'); } catch (e) {}
  }

  function errorText() {
    var el = document.querySelector('.ytp-error .ytp-error-content-wrap-reason, .ytp-error-content-wrap-reason');
    return el && el.offsetParent !== null ? (el.innerText || '').trim() : '';
  }

  /** Por qué no suena (para el registro): estado del reproductor, del vídeo y respuesta de YouTube. */
  function diag() {
    var p = player(), v = vid(), out = [];
    try { out.push('estado ' + p.getPlayerState()); } catch (e) { out.push('sin reproductor'); }
    if (v) {
      out.push('vídeo listo ' + v.readyState + ' red ' + v.networkState + (v.error ? ' error ' + v.error.code : '') +
               (v.paused ? ' pausado' : ' en marcha') + ' t ' + (v.currentTime || 0).toFixed(1));
    } else {
      out.push('sin vídeo');
    }
    try {
      var pr = p.getPlayerResponse ? p.getPlayerResponse() : null;
      var ps = pr && pr.playabilityStatus;
      out.push(ps ? 'YouTube ' + ps.status + (ps.reason ? ' (' + ps.reason + ')' : '') : 'YouTube sin respuesta');
    } catch (e) {}
    var shown = errorText();
    if (shown) out.push('aviso «' + shown + '»');
    if (adShowing()) out.push('anuncio');
    try {
      // Formato (blob = MSE/MMS, https = HLS) y si llegan datos del vídeo.
      var src = (v && v.currentSrc) || '';
      var kind = !src ? '-' : src.indexOf('blob:') === 0 ? 'MSE' : /m3u8|manifest/.test(src) ? 'HLS' : 'archivo';
      if (kind === 'archivo') {
        try { var q = new URL(src).searchParams; kind += ' itag ' + q.get('itag') + ' ' + (q.get('mime') || ''); } catch (e) {}
      }
      out.push('fuente ' + kind + ' (MSE ' + (window.MediaSource ? 'sí' : 'no') + ', MMS ' + (window.ManagedMediaSource ? 'sí' : 'no') + ')');
      var vt = v && v.videoTracks;
      if (vt) {
        var on = 0;
        for (var k = 0; k < vt.length; k++) if (vt[k].selected) on++;
        out.push('pistas de vídeo ' + vt.length + ' (activas ' + on + ', solo audio ' + (S.audioOnly ? 'sí' : 'no') + ')');
      }
      out.push('visibilidad ' + realVisibility());
      if (v && v.buffered && v.buffered.length) out.push('búfer hasta ' + v.buffered.end(v.buffered.length - 1).toFixed(1) + ' s');
      var media = performance.getEntriesByType('resource').filter(function (e) { return /googlevideo|videoplayback/.test(e.name); });
      var bytes = 0;
      media.forEach(function (e) { bytes += e.transferSize || e.encodedBodySize || 0; });
      out.push('peticiones de vídeo ' + media.length + ' (' + Math.round(bytes / 1024) + ' KB)');
    } catch (e) {}
    return out.join(', ');
  }

  /** Avisa de que ya suena en cuanto pasa (sin esperar a la siguiente comprobación). */
  function checkStarted() {
    if (S.startedAt || !S.current || adShowing()) return;
    var p = player(), v = vid();
    if (!p || !v || v.paused || v.ended || !(v.currentTime > 0)) return;
    var data = null, state = -2;
    try { data = p.getVideoData ? p.getVideoData() : null; state = p.getPlayerState(); } catch (e) {}
    // Estado 1 de la canción pedida (no los últimos instantes de la anterior).
    if (!data || data.video_id !== S.current || state !== 1) return;
    S.startedAt = now();
    post({ ev: 'started', id: S.current, ms: S.startedAt - S.loadAt });
  }
  ['playing', 'timeupdate'].forEach(function (t) {
    // Justo después de que el reproductor de YouTube atienda el mismo aviso (y cambie su estado).
    document.addEventListener(t, function (e) { if (e.target instanceof HTMLMediaElement) setTimeout(checkStarted, 0); }, true);
  });

  /**
   * La canción no arranca: a veces WebKit se queda parado tras cambiar de canción (sin cargar o en
   * pausa). En vez de esperar al reinicio completo del reproductor, se empuja antes:
   * a los 2,5 s se pide «play»; a los 6 s se vuelve a pedir la canción. Mientras esté descargando
   * (estado 3) no se toca.
   */
  function nudge(state, mine) {
    if (!S.want || S.hold || S.startedAt || S.errorFor === S.current || adShowing()) return;
    var waited = now() - S.loadAt, p = player();
    if (S.nudges === 0 && waited > 2500) {
      S.nudges = 1;
      if (state !== 3) { play(); post({ ev: 'nudge', id: S.current, what: 'play a los 2,5 s (estado ' + state + ')' }); }
    } else if (S.nudges === 1 && waited > 6000 && (state === -1 || state === 5 || state === 2 || !mine)) {
      S.nudges = 2;
      S.reloadAt = now();
      try { p.loadVideoById({ videoId: S.current, startSeconds: 0 }); if (p.unMute) p.unMute(); } catch (e) {}
      post({ ev: 'nudge', id: S.current, what: 'otra vez la canción a los 6 s (estado ' + state + ')' });
    }
  }

  setInterval(function () {
    readyNow();
    neutralizeAd();
    var p = player(), v = vid();
    if (!p || !S.current || !apiReady()) return;
    var data = null, state = -2, t = 0, d = 0;
    try { data = p.getVideoData ? p.getVideoData() : null; } catch (e) {}
    try { state = p.getPlayerState(); } catch (e) {}
    try { t = p.getCurrentTime(); d = p.getDuration(); } catch (e) {}
    var ad = adShowing();
    var mine = !!(data && data.video_id === S.current);
    var playing = !!(v && !v.paused && !v.ended && !ad && state === 1 && mine);
    if (playing && !S.startedAt && t > 0) {
      S.startedAt = now();
      post({ ev: 'started', id: S.current, ms: S.startedAt - S.loadAt });
    }
    nudge(state, mine);
    if (mine && state === 0 && !ad) onEnded();

    // Canción que no se puede reproducir aquí (quitada, solo en YouTube, etc.)
    if (S.errorFor !== S.current) {
      var reason = '', status = '';
      try {
        var pr = p.getPlayerResponse ? p.getPlayerResponse() : null;
        var ps = pr && pr.playabilityStatus;
        // Las canciones quitadas o inexistentes no traen videoDetails: vale si el reproductor ya está en ella.
        var forThis = pr && (pr.videoDetails ? pr.videoDetails.videoId === S.current : (mine && now() - S.loadAt > 1200));
        if (ps && ps.status && ps.status !== 'OK' && forThis) { status = ps.status; reason = ps.reason || ''; }
      } catch (e) {}
      if (!status && now() - S.loadAt > 1500) { reason = errorText(); if (reason) status = 'ERROR'; }
      if (status) {
        S.errorFor = S.current;
        post({ ev: 'error', id: S.current, status: status, reason: reason });
      }
    }
    // Lleva demasiado sin empezar: la app decide (reintentar o saltar).
    if (S.want && !S.startedAt && !S.stallPosted && !ad && S.errorFor !== S.current && now() - S.loadAt > 9000) {
      S.stallPosted = true;
      post({ ev: 'stall', id: S.current, state: state, reason: 'no empieza', diag: diag() });
    }

    var key = [S.current, Math.floor(t), Math.round(d), playing, ad, state, S.want].join('|');
    if (key !== S.lastPost) {
      S.lastPost = key;
      post({ ev: 'state', id: S.current, index: S.index, t: t, d: d, playing: playing, ad: ad, state: state, want: S.want });
    }
  }, 250);

  // ---------------------------------------------------------------- 8. Karaoke: bajar la voz
  // La voz principal suele ir en el centro de la mezcla (igual en los dos altavoces): restando un canal
  // del otro casi desaparece. Los graves, que también van al centro, se devuelven con un filtro.
  // Usa Web Audio: el vídeo queda conectado a él hasta que la app vuelve a abrir el reproductor.
  var K = null;
  function karaokeGraph(v) {
    if (K) return K.el === v ? K : null;
    var AC = window.AudioContext || window.webkitAudioContext;
    if (!AC || !v) return null;
    try {
      var ctx = new AC();
      var src = ctx.createMediaElementSource(v);
      var dry = ctx.createGain(), wet = ctx.createGain();
      var split = ctx.createChannelSplitter(2), merge = ctx.createChannelMerger(2);
      var minusRight = ctx.createGain(), side = ctx.createGain();
      var bass = ctx.createBiquadFilter(), probe = ctx.createAnalyser();
      minusRight.gain.value = -1;
      bass.type = 'lowpass'; bass.frequency.value = 140;
      probe.fftSize = 1024;
      src.connect(dry); dry.connect(ctx.destination);                       // normal
      src.connect(split);
      split.connect(side, 0); split.connect(minusRight, 1); minusRight.connect(side);   // izquierda − derecha
      side.connect(merge, 0, 0); side.connect(merge, 0, 1);
      merge.connect(wet); src.connect(bass); bass.connect(wet);             // sin voz + graves
      wet.connect(ctx.destination);
      src.connect(probe);
      dry.gain.value = 1; wet.gain.value = 0;
      K = { ctx: ctx, el: v, dry: dry, wet: wet, probe: probe };
      return K;
    } catch (e) {
      post({ ev: 'karaoke', ok: false, on: false, routed: false, reason: 'Web Audio: ' + e });
      return null;
    }
  }
  function karaokeLevel() {
    var a = new Float32Array(K.probe.fftSize), m = 0;
    K.probe.getFloatTimeDomainData(a);
    for (var i = 0; i < a.length; i++) { var x = Math.abs(a[i]); if (x > m) m = x; }
    return m;
  }
  function setKaraoke(on) {
    if (!on && !K) { post({ ev: 'karaoke', ok: true, on: false, routed: false }); return; }
    var v = vid(), k = karaokeGraph(v);
    if (!k) { post({ ev: 'karaoke', ok: false, on: false, routed: !!K, reason: 'sin vídeo o sin Web Audio' }); return; }
    try { k.ctx.resume(); } catch (e) {}
    var t = k.ctx.currentTime;
    k.dry.gain.setTargetAtTime(on ? 0 : 1, t, 0.04);
    k.wet.gain.setTargetAtTime(on ? 1 : 0, t, 0.04);
    post({ ev: 'karaoke', ok: true, on: !!on, routed: true });
    if (!on) return;
    // Si iOS no deja leer el sonido de esta canción, por Web Audio solo llega silencio: se avisa.
    var heard = false, checks = 0, idle = 0;
    var timer = setInterval(function () {
      if (!K || !v.isConnected) { clearInterval(timer); return; }
      if (v.paused || adShowing()) { if (++idle > 120) clearInterval(timer); return; }
      checks++;
      if (karaokeLevel() > 0.0005) heard = true;
      if (heard || checks >= 16) {
        clearInterval(timer);
        if (!heard) post({ ev: 'karaoke', ok: false, on: false, routed: true, reason: 'silencio' });
      }
    }, 250);
  }
  document.addEventListener('play', function (e) {
    if (K && e.target === K.el) { try { K.ctx.resume(); } catch (err) {} }
  }, true);

  // ---------------------------------------------------------------- 7. Órdenes de la app
  var api = {
    setQueue: function (items, index) { S.queue = items || []; if (typeof index === 'number') S.index = index; },
    append: function (items) { S.queue = S.queue.concat(items || []); },
    insertNext: function (items) { var at = Math.max(S.index + 1, 0); S.queue = S.queue.slice(0, at).concat(items || [], S.queue.slice(at)); },
    playIndex: function (index, start) { return load(index, start); },
    // El reproductor se abrió ya con esta canción (autoplay): se adopta sin recargarla.
    adopt: function (items, index) {
      S.queue = items || [];
      var item = S.queue[index]; if (!item) return;
      var p = player(), data = null;
      try { data = p && p.getVideoData ? p.getVideoData() : null; } catch (e) {}
      if (!data || data.video_id !== item.id) { load(index, 0); return; }
      begin(item, index);
      if (p.unMute) p.unMute();
      quality();
      play();
    },
    play: play,
    pause: pause,
    next: function () { return next(false); },
    previous: previous,
    seek: seek,
    setRepeat: function (mode) { S.repeat = mode; },
    setRate: function (r) { S.rate = r; var v = vid(); if (v && !adShowing()) v.playbackRate = r; },
    setHold: function (on) { S.hold = !!on; if (!on && S.want) play(); },
    background: function (on) {
      S.bg = !!on; S.bgAt = now();
      var v = vid();
      if (on) { audioOnly(v); if (S.want && !S.hold && v && v.paused && !v.ended) tryPlay(v); }
    },
    setAudioOnly: function (on) { S.audioOnly = !!on; audioOnly(vid()); },
    setQuality: function (mode) { S.quality = mode === 'auto' || mode === 'alta' ? mode : 'datos'; quality(); },
    setStopAfter: function (on) { S.stopAfter = !!on; },
    karaoke: function (on) { setKaraoke(!!on); },
    // Bajar la música mientras habla el DJ (y volver a subirla), con un fundido corto.
    duck: function (level) {
      var target = Math.max(0, Math.min(100, Number(level) || 0));
      var from = S.duck == null ? 100 : S.duck;
      S.duck = target >= 100 ? null : target;
      clearInterval(S.duckTimer);
      var step = 0, steps = 8;
      S.duckTimer = setInterval(function () {
        step += 1;
        var p = player();
        if (p && p.setVolume) p.setVolume(Math.round(from + (target - from) * step / steps));
        if (step >= steps) clearInterval(S.duckTimer);
      }, 50);
    },
    resume: function () { if (S.want) play(); },
    remote: function (action, arg) { if (remote[action]) remote[action](arg); },   // para las pruebas
    report: function () { post({ ev: 'diag', id: S.current, text: diag() }); },
    status: function () {
      var p = player(), v = vid();
      return { current: S.current, index: S.index, want: S.want, ad: adShowing(), ready: apiReady(),
               t: v ? v.currentTime : 0, paused: v ? v.paused : true, queue: S.queue.length,
               state: p && p.getPlayerState ? p.getPlayerState() : -2 };
    }
  };
  window.__prisma = api;

  window.addEventListener('message', function (e) {
    // Solo órdenes de la página de Prisma (https://localhost), nunca de otra web.
    if (e.source !== window.parent || e.origin !== 'https://localhost') return;
    var d = e.data;
    if (!d || typeof d !== 'object' || typeof d.prisma !== 'string') return;
    var fn = api[d.prisma];
    if (typeof fn !== 'function') return;
    try { fn.apply(null, d.args || []); } catch (err) { post({ ev: 'error', id: S.current, status: 'SCRIPT', reason: d.prisma + ': ' + err }); }
  });
})();
