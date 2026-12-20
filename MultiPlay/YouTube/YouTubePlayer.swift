import AVFoundation
import UIKit
import WebKit

/// Qué está sonando ahora: la música guardada o YouTube (lo último que se puso en marcha).
final class Activity: ObservableObject {
    enum Source { case local, youtube }
    static let shared = Activity()
    @Published var source: Source?
}

/// Reproductor de YouTube de la app, con interfaz propia (como Spotify).
///
/// Por debajo usa el reproductor oficial integrado de YouTube en modo de privacidad
/// (youtube-nocookie.com), que no pone anuncios. La app nunca descarga ni extrae el audio.
/// La página (player.html) y su control (player.js) están probados contra YouTube real.
final class YouTubePlayer: NSObject, ObservableObject {
    static let shared = YouTubePlayer()
    /// Origen de player.html. No se pide nada a esta dirección: solo identifica la página ante YouTube.
    static let pageOrigin = URL(string: "https://localhost/")!
    /// Canción con la que se precarga el reproductor (no suena).
    static let warmID = "kJQP7kiw5Fk"

    @Published private(set) var queue: [YouTubeSong] = []
    @Published private(set) var index = -1
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var shuffle = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published private(set) var isReady = false
    @Published private(set) var blockerActive = false
    @Published private(set) var notice: String?
    /// Karaoke: la voz está bajada.
    @Published private(set) var voiceReduced = false

    var current: YouTubeSong? { queue.indices.contains(index) ? queue[index] : nil }
    /// Cuándo llegó el último tiempo del reproductor (para saber el segundo exacto entre avisos).
    private(set) var elapsedAt = Date()
    /// El sonido pasa por el filtro de karaoke (hasta que se vuelve a abrir el reproductor).
    private var voiceRouted = false

    let webView: WKWebView
    private(set) var wantsPlay = false
    private var pageLoaded = false
    private var started = false
    private var pending: [String] = []
    /// Reinicios del reproductor ya intentados por canción.
    private var retries: [String: Int] = [:]
    /// Ventana propia para el reproductor cuando la app corre solo en CarPlay (sin la del iPhone).
    private var fallbackWindow: UIWindow?
    private var failures = 0
    private var radioSeed: String?
    private var loadingRadio = false
    /// Quien elige lo que sigue en lugar de la radio (el DJ). Se suelta al poner otra cosa.
    private var feed: (() async -> [YouTubeSong])?
    private var feedAskedAt = -1
    /// Se avisa cuando otra cosa sustituye a quien elegía lo siguiente.
    var onFeedReplaced: (() -> Void)?
    /// ¿Elige alguien (el DJ) lo que sigue?
    var hasFeed: Bool { feed != nil }
    private var unshuffled: [YouTubeSong] = []
    private var lastCommand = Date.distantPast
    private var watchdog: DispatchWorkItem?
    private var noticeWork: DispatchWorkItem?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var resumeAfterInterruption = false
    /// Punto donde seguir lo recuperado al abrir la app.
    private var resumeAt: Double?

    private override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsPictureInPictureMediaPlayback = false
        config.allowsAirPlayForMediaPlayback = true
        config.applicationNameForUserAgent = "Version/18.0 Mobile/15E148 Safari/604.1"
        config.websiteDataStore = .default()
        let content = WKUserContentController()
        if let script = Self.resource("player", "js") {
            // También dentro del reproductor integrado (es otra página dentro de la nuestra).
            content.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        } else {
            Log.add("Falta player.js en la app")
        }
        config.userContentController = content
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 200, height: 113), configuration: config)
        super.init()

        content.add(WeakHandler(self), name: "prisma")
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(willResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(didBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(interruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(routeChanged(_:)), name: AVAudioSession.routeChangeNotification, object: nil)

        AdBlock.install(into: content) { [weak self] ok in
            self?.blockerActive = ok
            Log.add(ok ? "Bloqueo de anuncios activo" : "Bloqueo de anuncios no disponible")
            self?.start()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.start() }
    }

    static func resource(_ name: String, _ ext: String) -> String? {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    private func start() {
        guard !started else { return }
        started = true
        loadPage()
    }

    private func loadPage() {
        pageLoaded = false
        isReady = false
        guard let html = Self.resource("player", "html") else {
            Log.add("Falta player.html en la app")
            return
        }
        webView.loadHTMLString(html, baseURL: Self.pageOrigin)
    }

    // MARK: - Cola

    /// Pone a sonar `songs` desde `start`. Con `radio`, al acabarse sigue con canciones parecidas.
    func play(_ songs: [YouTubeSong], startAt start: Int = 0, radio: Bool = true,
              feed: (() async -> [YouTubeSong])? = nil) {
        guard songs.indices.contains(start) else { return }
        if self.feed != nil {
            self.feed = nil
            onFeedReplaced?()
        }
        self.feed = feed
        feedAskedAt = -1
        takeOver()
        resumeAt = nil
        queue = songs
        unshuffled = songs
        shuffle = false
        radioSeed = radio ? nil : "-"
        failures = 0
        retries = [:]
        if UIApplication.shared.applicationState != .active { Log.add("Poner «\(songs[start].title)»\(Self.context)") }
        wantsPlay = true
        markCommand()
        // Primero la orden al reproductor (trabaja en otro proceso mientras la app se actualiza).
        send("setQueue", items(songs), -1)
        send("playIndex", start, 0)
        isPlaying = false
        isBuffering = true
        setIndex(start)
        armWatchdog()
    }

    /// Toca una canción suelta (búsqueda, recientes): suena y después vienen otras parecidas.
    func playSong(_ song: YouTubeSong) {
        play([song], startAt: 0, radio: true)
    }

    func jump(to position: Int) {
        guard queue.indices.contains(position) else { return }
        takeOver()
        resumeAt = nil
        wantsPlay = true
        markCommand()
        send("playIndex", position, 0)
        isBuffering = true
        setIndex(position)
        armWatchdog()
    }

    func playNext(_ song: YouTubeSong) {
        guard current != nil else { playSong(song); return }
        queue.insert(song, at: index + 1)
        unshuffled.append(song)
        send("insertNext", [song.playerItem])
        show("Sonará a continuación")
    }

    func addToQueue(_ song: YouTubeSong) {
        guard current != nil else { playSong(song); return }
        queue.append(song)
        unshuffled.append(song)
        send("append", [song.playerItem])
        show("Añadida a la cola")
    }

    func toggleShuffle() {
        shuffle.toggle()
        guard let song = current else { return }
        if shuffle {
            unshuffled = queue
            let upcoming = queue.count > index + 1 ? Array(queue[(index + 1)...]) : []
            queue = Array(queue[...index]) + upcoming.shuffled()
        } else if let position = unshuffled.firstIndex(of: song) {
            queue = unshuffled
            index = position
        }
        send("setQueue", items(queue), index)
        extendWithRadioIfNeeded()
    }

    /// Cambia lo que viene después de la canción que suena (el DJ cambia de rumbo).
    func replaceUpcoming(_ songs: [YouTubeSong]) {
        guard current != nil else { return }
        queue = Array(queue[...index]) + songs.filter { $0.id != current?.id }
        unshuffled = queue
        feedAskedAt = -1
        send("setQueue", items(queue), index)
    }

    /// El DJ deja de elegir: lo que suena sigue y, al acabarse, vuelve la radio normal.
    func dropFeed() {
        feed = nil
        feedAskedAt = -1
        radioSeed = nil
    }

    /// Baja (o devuelve) el volumen de la música mientras habla el DJ.
    func duck(_ level: Int) { send("duck", level) }

    func cycleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
        send("setRepeat", repeatMode.name)
    }

    private func setIndex(_ position: Int) {
        guard queue.indices.contains(position) else { return }
        index = position
        elapsed = 0
        elapsedAt = Date()
        duration = queue[position].duration
        YouTubeLibrary.shared.remember(queue[position])
        ListeningStats.shared.played(queue[position])
        // Las canciones parecidas se piden cuando ya suena (o a los pocos segundos): así no compiten
        // con el arranque de la canción por la conexión.
        let id = queue[position].id
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.current?.id == id else { return }
            self.extendWithRadioIfNeeded()
        }
    }

    /// Quedan pocas canciones: se añaden otras parecidas (la «radio» de YouTube Music).
    private func extendWithRadioIfNeeded(force: Bool = false, then: ((Bool) -> Void)? = nil) {
        if let feed {
            // El DJ decide lo siguiente (aunque la radio automática esté apagada).
            guard force || queue.count - index <= 3, !loadingRadio, force || feedAskedAt != queue.count
            else { then?(false); return }
            loadingRadio = true
            feedAskedAt = queue.count
            Task { [weak self] in
                let songs = await feed()
                await MainActor.run {
                    guard let self else { return }
                    self.loadingRadio = false
                    let known = Set(self.queue.map(\.id))
                    let fresh = songs.filter { !known.contains($0.id) }
                    if !fresh.isEmpty {
                        self.queue.append(contentsOf: fresh)
                        self.unshuffled.append(contentsOf: fresh)
                        self.send("append", self.items(fresh))
                        Log.add("DJ: +\(fresh.count) canciones")
                    }
                    then?(!fresh.isEmpty)
                }
            }
            return
        }
        guard AppSettings.shared.autoRadio, radioSeed != "-", let seed = current ?? queue.last,
              force || queue.count - index <= 3,
              !loadingRadio, radioSeed != seed.id else { then?(false); return }
        loadingRadio = true
        radioSeed = seed.id
        Task { [weak self] in
            let songs = (try? await YouTubeSearch.radio(for: seed.id)) ?? []
            await MainActor.run {
                guard let self else { return }
                self.loadingRadio = false
                let known = Set(self.queue.map(\.id))
                var fresh = songs.filter { !known.contains($0.id) }
                if self.shuffle { fresh.shuffle() }
                if !fresh.isEmpty {
                    self.queue.append(contentsOf: fresh)
                    self.unshuffled.append(contentsOf: fresh)
                    self.send("append", self.items(fresh))
                    Log.add("Radio de «\(seed.title)»: +\(fresh.count) canciones")
                }
                then?(!fresh.isEmpty)
            }
        }
    }

    // MARK: - Controles

    func toggle() { (isPlaying || (wantsPlay && isBuffering)) ? pause() : resume() }

    func resume() {
        guard current != nil else { return }
        takeOver()
        wantsPlay = true
        markCommand()
        if let at = resumeAt, isReady {
            // Lo recuperado al abrir la app: empieza en el punto donde se quedó.
            resumeAt = nil
            send("setQueue", items(queue), -1)
            send("playIndex", index, at)
        } else if isReady {
            send("play")
        } else {
            bootPlayer()
        }
        if !isPlaying { isBuffering = true; armWatchdog() }
    }

    func pause() {
        wantsPlay = false
        isPlaying = false
        isBuffering = false
        markCommand()
        cancelWatchdog()
        send("pause")
    }

    func next() {
        guard !queue.isEmpty else { return }
        // Saltada a los pocos segundos: cuenta para no sugerirla tanto.
        if let song = current, elapsed > 0.5, elapsed < 20 { ListeningStats.shared.skipped(song) }
        takeOver()
        wantsPlay = true
        markCommand()
        send("next")
    }

    func previous() {
        guard !queue.isEmpty else { return }
        takeOver()
        wantsPlay = true
        markCommand()
        send("previous")
    }

    func seek(to seconds: Double) {
        elapsed = seconds
        elapsedAt = Date()
        markCommand()
        send("seek", seconds)
    }

    /// Va a sonar la música guardada: YouTube se calla.
    func pauseForOtherAudio() {
        guard isPlaying || wantsPlay else { return }
        pause()
    }

    private func takeOver() {
        Activity.shared.source = .youtube
        ensureHosted()
        // En segundo plano (CarPlay con el iPhone bloqueado) el audio tiene que estar activo antes de
        // pedir que suene, o iOS no deja empezar.
        if UIApplication.shared.applicationState != .active { AudioSessionSetup.activate() }
        if LocalPlayer.shared.isPlaying { LocalPlayer.shared.pause() }
        LocalPlayer.shared.releaseNowPlaying()
    }

    private func markCommand() { lastCommand = Date() }

    // MARK: - Comunicación con la página

    private func items(_ songs: [YouTubeSong]) -> [[String: String]] { songs.map(\.playerItem) }

    private func send(_ name: String, _ args: Any...) {
        var payload: [Any] = [name]
        payload.append(contentsOf: args)
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else {
            Log.add("Orden no válida para el reproductor: \(name)")
            return
        }
        run("window.prisma && prisma.cmd.apply(null, \(json))")
    }

    private func run(_ script: String) {
        guard pageLoaded else { pending.append(script); return }
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    /// Abre el reproductor integrado: con la canción actual sonando o, si no, precargado en silencio.
    /// `start`: segundo donde empezar (al volver a abrirlo a mitad de canción).
    private func bootPlayer(start: Double = 0) {
        guard pageLoaded else { return }
        isReady = false
        voiceRouted = false
        voiceReduced = false
        let at = Int(max(start.isFinite ? start : 0, 0))
        if wantsPlay, let song = current, YouTubeSearch.isValidID(song.id) {
            run("prisma.boot('\(song.id)', true, \(at))")
            send("adopt", items(queue), index)
        } else {
            let id = current.map(\.id).flatMap { YouTubeSearch.isValidID($0) ? $0 : nil } ?? Self.warmID
            run("prisma.boot('\(id)', false, \(current == nil ? 0 : at))")
            if !queue.isEmpty { send("setQueue", items(queue), index) }
        }
        send("setRepeat", repeatMode.name)
        applySettings()
    }

    /// Pasa los ajustes (calidad, solo audio) al reproductor.
    func applySettings() {
        let settings = AppSettings.shared
        send("setAudioOnly", settings.audioOnly)
        send("setQuality", settings.youtubeQuality.rawValue)
    }

    // MARK: - Karaoke

    /// El segundo de la canción ahora mismo (el reproductor avisa una vez por segundo; entre medias se calcula).
    func position(at date: Date = Date()) -> Double {
        guard isPlaying else { return elapsed }
        return elapsed + min(max(date.timeIntervalSince(elapsedAt), 0), 1.2)
    }

    /// Bajar (o devolver) la voz de la canción.
    func setVoiceReduced(_ on: Bool) {
        guard current != nil else { return }
        send("karaoke", on)
    }

    /// Al salir del karaoke: si el sonido pasó por el filtro, se vuelve a abrir el reproductor en el
    /// mismo punto, para que siga sonando como siempre (también con el móvil bloqueado).
    func endKaraoke() {
        guard voiceRouted else { voiceReduced = false; return }
        reopenPlayer()
    }

    private func reopenPlayer() {
        let at = position()
        bootPlayer(start: at)
        elapsed = at
        elapsedAt = Date()
        if wantsPlay { isBuffering = true; armWatchdog() }
    }

    /// Temporizador: parar al acabar la canción que suena.
    func stopAfterCurrent(_ on: Bool) { send("setStopAfter", on) }

    /// Recupera lo que sonaba al cerrar la app (en pausa; al pulsar play sigue en el mismo punto).
    func restore(_ songs: [YouTubeSong], index position: Int, at seconds: Double) {
        guard songs.indices.contains(position), current == nil else { return }
        queue = songs
        unshuffled = songs
        index = position
        elapsed = seconds
        duration = songs[position].duration
        resumeAt = seconds
        wantsPlay = false
        Activity.shared.source = .youtube
        if isReady { send("setQueue", items(queue), index) }
    }

    fileprivate func received(_ body: Any) {
        guard let message = body as? [String: Any], let event = message["ev"] as? String else { return }
        let id = message["id"] as? String
        switch event {
        case "page":
            pageLoaded = true
            pending.removeAll()   // bootPlayer lo vuelve a mandar todo desde el estado de la app
            bootPlayer()
        case "ready":
            isReady = true
            applySettings()
            if let at = resumeAt, wantsPlay {   // se pulsó play antes de estar listo
                resumeAt = nil
                send("setQueue", items(queue), -1)
                send("playIndex", index, at)
            }
            Log.add("Reproductor de YouTube listo")
        case "track":
            if let position = Self.number(message["index"]).map({ Int($0) }),
               queue.indices.contains(position), queue[position].id == id, position != index {
                setIndex(position)
                if wantsPlay { isBuffering = true; armWatchdog() }
            }
        case "started":
            guard id == current?.id else { return }
            isBuffering = false
            isPlaying = true
            elapsedAt = Date()
            failures = 0
            cancelWatchdog()
            if let ms = Self.number(message["ms"]) { Log.add("Suena «\(current?.title ?? "")» (\(Int(ms)) ms)") }
            if feed != nil, let song = current { Task { @MainActor in DJ.shared.songStarted(song) } }
            extendWithRadioIfNeeded()
        case "nudge":
            Log.add("«\(current?.title ?? id ?? "")» tardaba: \(message["what"] as? String ?? "empujón")")
        case "state":
            guard id == current?.id else { return }
            let playing = message["playing"] as? Bool ?? false
            if let t = Self.number(message["t"]), t.isFinite, abs(t - elapsed) > 0.25 { elapsed = t; elapsedAt = Date() }
            if let d = Self.number(message["d"]), d.isFinite, d > 1, abs(d - duration) > 0.5 { duration = d }
            if Date().timeIntervalSince(lastCommand) > 0.8, let want = message["want"] as? Bool { wantsPlay = want }
            if playing != isPlaying { isPlaying = playing; elapsedAt = Date() }
            let buffering = wantsPlay && !playing
            if buffering != isBuffering { isBuffering = buffering }
        case "userPause":
            if pauseLooksLikeIOS() {
                // Llegó antes que el aviso de «segundo plano»: no la pediste tú.
                Log.add("Pausa de iOS al salir o bloquear: se reanuda")
                wantsPlay = true
                send("play")
                return
            }
            wantsPlay = false
            isPlaying = false
            isBuffering = false
        case "sleepStop":
            wantsPlay = false
            isPlaying = false
            isBuffering = false
            SleepTimer.shared.finished()
        case "userPlay":
            wantsPlay = true
            takeOver()
        case "remote":
            let action = message["action"] as? String ?? ""
            Log.add("Pantalla bloqueada: \(action)")
            if action == "pause" {
                wantsPlay = false
                isPlaying = false
                isBuffering = false
            } else if action != "seek" {
                wantsPlay = true
                takeOver()
            }
        case "queueEnd":
            let last = index
            let auto = message["auto"] as? Bool ?? false
            extendWithRadioIfNeeded(force: true) { [weak self] added in
                guard let self else { return }
                if added, self.queue.count > last + 1 {
                    self.wantsPlay = true
                    self.setIndex(last + 1)
                    self.send("playIndex", last + 1, 0)
                    self.armWatchdog()
                } else if auto {
                    self.wantsPlay = false
                    self.isPlaying = false
                    self.isBuffering = false
                }
            }
        case "error":
            fail(id, reason: [message["status"] as? String, message["reason"] as? String]
                .compactMap { $0 }.joined(separator: ": "))
        case "stall":
            guard let id, id == current?.id else { return }
            if let diag = message["diag"] as? String { Log.add("Diagnóstico: \(diag)") }
            if shouldRetry(id) {
                Log.add("«\(current?.title ?? id)» no empieza: reiniciando el reproductor\(Self.context)")
                bootPlayer()
                armWatchdog()
            } else {
                fail(id, reason: "no empieza")
            }
        case "karaoke":
            if let routed = message["routed"] as? Bool { voiceRouted = routed }
            if message["ok"] as? Bool == true {
                voiceReduced = message["on"] as? Bool ?? false
            } else {
                voiceReduced = false
                Log.add("Karaoke: no se pudo bajar la voz (\(message["reason"] as? String ?? "-"))")
                show("Aquí no se puede bajar la voz de esta canción")
                if voiceRouted { reopenPlayer() }   // vuelve a sonar normal
            }
        case "diag":
            Log.add("Diagnóstico: \(message["text"] as? String ?? "?")")
        case "ad":
            Log.add("Anuncio silenciado y saltado")
        case "autoResume":
            Log.add("Reanudado tras la pausa de iOS (\(message["why"] as? String ?? "-"))")
        default:
            break
        }
    }

    private func fail(_ id: String?, reason: String) {
        guard let id, let song = current, song.id == id else { return }
        failures += 1
        cancelWatchdog()
        Log.add("YouTube no puede reproducir «\(song.title)»: \(reason)")
        if failures >= 4 {
            wantsPlay = false
            isBuffering = false
            show("No se pudo reproducir. Revisa tu conexión.")
            return
        }
        if index + 1 < queue.count {
            show("«\(song.title)» no está disponible. Siguiente…")
            jump(to: index + 1)
        } else {
            extendWithRadioIfNeeded(force: true) { [weak self] added in
                guard let self else { return }
                if added { self.jump(to: self.index + 1) } else {
                    self.wantsPlay = false
                    self.isBuffering = false
                    self.show("«\(song.title)» no está disponible.")
                }
            }
        }
    }

    private func armWatchdog() {
        watchdog?.cancel()
        guard let id = current?.id else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.wantsPlay, !self.isPlaying, self.current?.id == id else { return }
            self.send("report")   // si el reproductor contesta, el registro dirá por qué no suena
            if self.shouldRetry(id) {
                Log.add("Sin respuesta del reproductor: reiniciando\(Self.context)")
                self.bootPlayer()
                self.armWatchdog()
            } else {
                self.fail(id, reason: "sin respuesta")
            }
        }
        watchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 14, execute: work)
    }

    private func cancelWatchdog() {
        watchdog?.cancel()
        watchdog = nil
    }

    /// ¿Se vuelve a intentar? Con la app a la vista basta un reinicio; en segundo plano o en CarPlay
    /// (iPhone bloqueado) arrancar cuesta más y se insiste antes de saltar la canción.
    private func shouldRetry(_ id: String) -> Bool {
        let tries = retries[id, default: 0]
        guard tries < Self.retryLimit(foreground: UIApplication.shared.applicationState == .active) else { return false }
        retries[id] = tries + 1
        ensureHosted()
        AudioSessionSetup.activate()
        return true
    }

    static func retryLimit(foreground: Bool) -> Int { foreground ? 1 : 3 }

    /// Para el registro: dónde está la app cuando algo falla.
    static var context: String {
        let state: String
        switch UIApplication.shared.applicationState {
        case .active: state = "app a la vista"
        case .inactive: state = "app inactiva"
        default: state = "segundo plano"
        }
        let car = CarPlayStatus.connected ? ", CarPlay" : ""
        let window = shared.webView.window == nil ? ", sin ventana" : ""
        return " (\(state)\(car)\(window))"
    }

    /// El reproductor tiene que estar dentro de una ventana para que iOS lo deje cargar y sonar.
    /// Normalmente está en la de la app; si la app arrancó desde CarPlay con el iPhone bloqueado
    /// (o se cerró su ventana), se le pone una propia, invisible.
    func ensureHosted() {
        guard webView.window == nil else { return }
        let window = fallbackWindow ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 113))
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window.windowScene = scene
        }
        window.isUserInteractionEnabled = false
        window.alpha = 0.01
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue - 1)
        if window.rootViewController == nil { window.rootViewController = UIViewController() }
        webView.frame = CGRect(x: 0, y: 0, width: 200, height: 113)
        window.rootViewController?.view.addSubview(webView)
        window.isHidden = false
        fallbackWindow = window
        Log.add("Reproductor en ventana propia\(window.windowScene == nil ? " (solo CarPlay)" : "")")
    }

    /// Aviso breve en la parte de arriba de la app.
    func announce(_ text: String) { show(text) }

    private func show(_ text: String) {
        noticeWork?.cancel()
        notice = text
        let work = DispatchWorkItem { [weak self] in self?.notice = nil }
        noticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    // MARK: - Pantalla bloqueada y segundo plano

    /// ¿Sonaba YouTube justo al salir de la app o bloquear el móvil?
    private var playingWhenLeft = false
    private var leftAt = Date.distantPast
    private var routeLostAt = Date.distantPast

    @objc private func willResignActive() {
        noteLeaving()
        send("background", true)
    }

    private func noteLeaving() {
        if Date().timeIntervalSince(leftAt) > 2 || !playingWhenLeft {
            playingWhenLeft = (wantsPlay || isPlaying) && Activity.shared.source == .youtube
        }
        leftAt = Date()
    }

    /// iOS pausa a veces la reproducción al salir de la app o bloquear. ¿Esta pausa es de iOS?
    /// (Las tuyas llegan por la app o la pantalla bloqueada; las de auriculares y llamadas, por su aviso.)
    private func pauseLooksLikeIOS() -> Bool {
        playingWhenLeft && Date().timeIntervalSince(leftAt) < 4 && !resumeAfterInterruption
            && Date().timeIntervalSince(routeLostAt) > 2
            && UIApplication.shared.applicationState != .active
    }

    /// iOS pausa los vídeos web al bloquear o salir de la app: player.js lo deshace al momento.
    /// Aquí, por si acaso, se reactiva el audio y se insiste unos segundos.
    @objc private func didEnterBackground() {
        if Date().timeIntervalSince(leftAt) > 2 { noteLeaving() }
        send("background", true)
        guard wantsPlay || playingWhenLeft else { return }
        if !wantsPlay {   // la pausa de iOS llegó antes que el aviso: no era tuya
            Log.add("Pausa de iOS al salir de la app: se reanuda")
            wantsPlay = true
            send("play")
        }
        AudioSessionSetup.activate()   // modo «reproducción» (WebKit puede haberlo cambiado)
        if backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "prisma.youtube") { [weak self] in
                self?.endBackgroundTask()
            }
        }
        for delay in [0.3, 1.0, 2.0, 3.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.wantsPlay else { return }
                self.send("resume")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.endBackgroundTask() }
    }

    @objc private func didBecomeActive() {
        playingWhenLeft = false
        ensureHosted()
        send("background", false)
        if wantsPlay, !isPlaying { send("resume") }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// Llamadas, Siri, alarmas u otra app que se pone a sonar.
    @objc private func interruption(_ note: Notification) {
        guard let info = note.userInfo, let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
        DispatchQueue.main.async {
            if type == .began {
                self.resumeAfterInterruption = self.wantsPlay && Activity.shared.source == .youtube
                self.send("setHold", true)
            } else if options.contains(.shouldResume), self.resumeAfterInterruption {
                AudioSessionSetup.reactivate()
                self.send("setHold", false)
                self.resumeAfterInterruption = false
            } else {
                if self.resumeAfterInterruption { self.pause() }
                self.send("setHold", false)
                self.resumeAfterInterruption = false
            }
        }
    }

    /// Se desconectan los auriculares o el coche: pausa (y no sigue por el altavoz), salvo que
    /// en Ajustes se haya elegido seguir sonando.
    @objc private func routeChanged(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
        DispatchQueue.main.async {
            self.routeLostAt = Date()
            guard self.wantsPlay, Activity.shared.source == .youtube else { return }
            if AppSettings.shared.pauseOnDisconnect {
                self.pause()
            } else {
                self.send("resume")
            }
        }
    }
}

extension YouTubePlayer: WKNavigationDelegate {
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Log.add("El reproductor de YouTube se cerró; recargando\(Self.context)")
        isPlaying = false
        isReady = false
        ensureHosted()
        if UIApplication.shared.applicationState != .active { AudioSessionSetup.activate() }
        loadPage()   // al cargar, bootPlayer sigue con la canción si estaba sonando
    }

    /// El reproductor solo puede ser nuestra página con YouTube dentro: se bloquea cualquier intento
    /// de llevarlo a otra web, de abrir otra app o una ventana nueva.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        let url = navigationAction.request.url
        if WebGuard.allowsNavigation(to: url, mainFrame: mainFrame) {
            decisionHandler(.allow)
        } else {
            Log.add("Navegación bloqueada en el reproductor: \(url?.scheme ?? "?")://\(url?.host ?? "")")
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Log.add("Reproductor de YouTube: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Log.add("Reproductor de YouTube: \(error.localizedDescription)")
    }
}

extension RepeatMode {
    /// Nombre que entiende player.js.
    var name: String {
        switch self {
        case .off: return "off"
        case .all: return "all"
        case .one: return "one"
        }
    }
}

/// Evita que la página retenga al reproductor (WKUserContentController retiene a su receptor).
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: YouTubePlayer?
    init(_ target: YouTubePlayer) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // Solo nuestra página y el reproductor de YouTube pueden hablar con la app.
        let origin = message.frameInfo.securityOrigin
        guard WebGuard.trustsMessage(scheme: origin.protocol, host: origin.host) else {
            Log.add("Mensaje ignorado de \(origin.host)")
            return
        }
        target?.received(message.body)
    }
}
