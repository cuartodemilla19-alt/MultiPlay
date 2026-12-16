import AVFoundation
import MediaPlayer
import UIKit

enum RepeatMode: String {
    case off, all, one
}

/// Posición de reproducción. Va aparte del Player porque cambia dos veces por segundo:
/// así solo se redibujan las barras de progreso y la letra, no toda la interfaz.
final class PlaybackProgress: ObservableObject {
    @Published fileprivate(set) var elapsed: Double = 0
    @Published fileprivate(set) var duration: Double = 0

    /// Solo avisa a la interfaz si el cambio se nota (evita redibujar por décimas de segundo).
    func update(elapsed e: Double, duration d: Double) {
        let e = e.isFinite ? max(0, e) : 0
        let d = d.isFinite ? max(0, d) : 0
        if abs(elapsed - e) > 0.25 { elapsed = e }
        if abs(duration - d) > 0.5 { duration = d }
    }
}

/// Reproductor central: una sola cola que puede mezclar música del iPhone, YouTube,
/// SoundCloud, radio y enlaces. Cada elemento lo reproduce su motor
/// (NativeEngine, YouTubeController o SoundCloudPlayer) y aquí se decide qué suena después.
final class Player: ObservableObject {
    static let shared = Player()

    enum Backend { case native, youtube, soundcloud }

    @Published private(set) var queue: [MediaItem] = [] { didSet { Self.queueChangedForPage() } }
    @Published private(set) var index = 0 { didSet { if index != oldValue { Self.queueChangedForPage() } } }

    /// Avisa a la página de YouTube (Siguiente/Anterior de la pantalla bloqueada) de que la cola cambió.
    /// Siempre después: al arrancar, el reproductor restaura la sesión antes de existir del todo y
    /// llamar ahí a YouTubeController (que a su vez usa el reproductor) cerraba la app.
    private static func queueChangedForPage() {
        DispatchQueue.main.async { YouTubeController.shared.scheduleQueueSync() }
    }
    /// "Reproduciendo desde…"
    @Published private(set) var context = ""
    @Published private(set) var isPlaying = false
    /// Lo que pidió el usuario (o la cola): seguir sonando o no. A diferencia de `isPlaying`,
    /// no cambia si el sistema para el sonido un momento (llamada, Siri, bloqueo…).
    private(set) var wantsToPlay = false
    /// Sugeridas según lo que suena (mismo artista y género en el iPhone + parecidas de YouTube Music).
    @Published private(set) var suggestions: [MediaItem] = []
    @Published private(set) var suggestionsTitle = ""
    /// De dónde salen las sugeridas de internet (las pruebas lo sustituyen).
    var suggestionProvider: (MediaItem) async -> [MediaItem] = { await RadioMix.related(to: $0) }
    @Published private(set) var isBuffering = false
    @Published private(set) var artwork: UIImage?
    @Published private(set) var notice: String?
    @Published private(set) var isError = false
    @Published private(set) var sleepEnd: Date?
    @Published private(set) var sleepAfterTrack = false
    @Published var shuffle: Bool { didSet { shuffleChanged(from: oldValue) } }
    @Published var repeatMode: RepeatMode {
        didSet {
            defaults.set(repeatMode.rawValue, forKey: "repeatMode")
            Self.queueChangedForPage()
        }
    }
    /// Al terminar la cola sigue con canciones parecidas (radio de YouTube Music).
    @Published var autoRadio: Bool { didSet { defaults.set(autoRadio, forKey: "autoRadio") } }
    /// Canción o vídeo (para YouTube), como en YouTube Music.
    @Published var videoMode: Bool {
        didSet {
            defaults.set(videoMode, forKey: "videoMode")
            let audioOnly = !videoMode
            DispatchQueue.main.async { YouTubeController.shared.setAudioOnly(audioOnly) }
        }
    }

    let progress = PlaybackProgress()

    var current: MediaItem? { queue.indices.contains(index) ? queue[index] : nil }
    var upNext: [MediaItem] { index + 1 < queue.count ? Array(queue[(index + 1)...]) : [] }
    var elapsed: Double { progress.elapsed }
    var duration: Double { progress.duration }

    private var original: [MediaItem] = []
    private var loadedID: String?
    private var listened: Double = 0
    private var counted = false
    private var ticker: Timer?
    private var lastSessionSave = Date.distantPast
    private var lastStatsSave = Date()
    private var lastPublish = Date.distantPast
    private var artworkFor: String?
    private var suggestionsSeed: String?
    private var suggestionsTask: Task<Void, Never>?
    /// Qué hacer cuando lleguen las sugerencias: true = pasar a la primera, false = añadirlas a la cola.
    private var afterSuggestions: Bool?
    private var failures = 0
    private var changingShuffle = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private let defaults = UserDefaults.standard
    private let library = UserLibrary.shared

    private struct Session: Codable {
        var queue: [MediaItem]
        var original: [MediaItem]
        var index: Int
        var context: String
        var elapsed: Double
    }

    private init() {
        shuffle = defaults.bool(forKey: "shuffle")
        repeatMode = RepeatMode(rawValue: defaults.string(forKey: "repeatMode") ?? "") ?? .off
        autoRadio = defaults.object(forKey: "autoRadio") as? Bool ?? true
        videoMode = defaults.bool(forKey: "videoMode")
        restoreSession()

        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(routeChanged(_:)),
                       name: AVAudioSession.routeChangeNotification, object: nil)
        nc.addObserver(self, selector: #selector(willResignActive),
                       name: UIApplication.willResignActiveNotification, object: nil)
    }

    // MARK: - Reproducir listas

    /// Reproduce `items` empezando por `startAt`. Con `shuffled: true` empieza por una al azar.
    func play(_ items: [MediaItem], startAt i: Int = 0, from source: String, shuffled: Bool? = nil) {
        guard items.indices.contains(i) else { return }
        var list: [MediaItem] = []
        var start = 0
        for (j, item) in items.enumerated() {
            if j == i {
                start = list.count
                list.append(item)
            } else if !library.isHidden(item) {
                list.append(item)
            }
        }
        if let s = shuffled, s != shuffle {
            changingShuffle = true
            shuffle = s
            changingShuffle = false
        }
        if shuffled == true { start = Int.random(in: 0..<list.count) }
        original = list
        if shuffle {
            var rest = list
            let first = rest.remove(at: start)
            queue = [first] + rest.shuffled()
            index = 0
        } else {
            queue = list
            index = start
        }
        context = source
        suggestionsSeed = nil
        failures = 0
        startCurrent(autoplay: true, at: 0)
    }

    func playNext(_ item: MediaItem) {
        guard let cur = current else {
            play([item], from: item.kind.label)
            return
        }
        queue.insert(item, at: index + 1)
        if let pos = original.firstIndex(where: { $0.id == cur.id }) {
            original.insert(item, at: pos + 1)
        } else {
            original.append(item)
        }
        AppState.shared.toast("Sonará a continuación")
        prepareUpcoming()
    }

    func addToQueue(_ item: MediaItem) {
        guard current != nil else {
            play([item], from: item.kind.label)
            return
        }
        queue.append(item)
        original.append(item)
        AppState.shared.toast("Añadida a la cola")
    }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i
        startCurrent(autoplay: true, at: 0)
    }

    /// Quita canciones de "A continuación" (posiciones relativas a upNext).
    func removeUpNext(at offsets: IndexSet) {
        var next = upNext
        let removed = offsets.compactMap { next.indices.contains($0) ? next[$0].id : nil }
        next.remove(atOffsets: offsets)
        queue = Array(queue[...index]) + next
        for id in removed {
            if let pos = original.firstIndex(where: { $0.id == id }) { original.remove(at: pos) }
        }
    }

    func moveUpNext(from source: IndexSet, to destination: Int) {
        var next = upNext
        next.move(fromOffsets: source, toOffset: destination)
        queue = Array(queue[...index]) + next
        if !shuffle { original = queue }
    }

    func clearUpNext() {
        guard current != nil else { return }
        queue = Array(queue[...index])
        original = queue
    }

    /// Reproduce la canción y después canciones parecidas.
    func startRadio(from item: MediaItem) {
        play([item], from: "Radio de \(item.title)")
        continueWithSuggestions(play: false)
    }

    // MARK: - Controles

    func togglePlayPause() { isPlaying ? pause() : resume() }

    func resume() {
        guard let item = current else { return }
        wantsToPlay = true
        AudioRouter.shared.activate(.player)
        if isError || loadedID != item.id || !backendHasLoaded(item) {
            startCurrent(autoplay: true, at: item.isLive ? 0 : elapsed)
            return
        }
        switch item.kind.backend {
        case .native: NativeEngine.shared.play()
        case .youtube: YouTubeController.shared.resumeBackend()
        case .soundcloud: SoundCloudPlayer.shared.play()
        }
        isPlaying = true
        keepAliveInBackground()
        publishNowPlaying()
    }

    func pause() {
        guard let item = current else { return }
        wantsToPlay = false
        switch item.kind.backend {
        case .native: NativeEngine.shared.pause()
        case .youtube: YouTubeController.shared.pauseBackend()
        case .soundcloud: SoundCloudPlayer.shared.pause()
        }
        isPlaying = false
        isBuffering = false
        publishNowPlaying()
        saveSession()
    }

    func next() { advance(auto: false) }

    func previous() {
        if elapsed > 4 || index == 0 {
            seek(to: 0)
            return
        }
        index -= 1
        startCurrent(autoplay: true, at: 0)
    }

    // MARK: - Pantalla bloqueada: la página de YouTube ya hizo el cambio

    /// Las canciones de YouTube que la página puede poner ella sola con Siguiente/Anterior.
    var pageNeighbors: (next: MediaItem?, prev: MediaItem?, restart: Bool) {
        func youtube(_ item: MediaItem?) -> MediaItem? {
            guard let item, item.kind.backend == .youtube, YouTubeSearch.isValidID(item.ref) else { return nil }
            return item
        }
        var next: MediaItem?
        if index + 1 < queue.count {
            next = queue[index + 1]
        } else if repeatMode == .all && !shuffle {
            next = queue.first
        }
        let prev = index > 0 && queue.indices.contains(index - 1) ? queue[index - 1] : nil
        return (youtube(next), youtube(prev), index == 0)
    }

    /// La página ya cargó `ref` (Siguiente/Anterior en la pantalla bloqueada): la cola se pone al día.
    /// Se puede llamar varias veces con lo mismo (si el aviso llega tarde) sin saltar más canciones.
    func followPageTrack(ref: String, forward: Bool) {
        guard current?.ref != ref else { return }
        let candidate = forward ? index + 1 : index - 1
        var target: Int?
        if queue.indices.contains(candidate), queue[candidate].ref == ref {
            target = candidate
        } else if forward, index + 1 >= queue.count, queue.first?.ref == ref {
            target = 0
        } else {
            target = queue.firstIndex { $0.ref == ref && $0.kind.backend == .youtube }
        }
        guard let target else {
            DiagLog.shared.add("La canción que puso la página no está en la cola")
            return
        }
        index = target
        startCurrent(autoplay: true, at: 0)
    }

    /// La página ya movió la canción (barra de la pantalla bloqueada): solo se actualiza el tiempo.
    func notePageSeek(to seconds: Double) {
        guard let item = current, item.kind.backend == .youtube, seconds.isFinite else { return }
        progress.elapsed = max(0, seconds)
        publishNowPlaying()
    }

    func seek(to seconds: Double) {
        guard let item = current, !item.isLive, seconds.isFinite else { return }
        let t = max(0, seconds)
        if loadedID == item.id {
            switch item.kind.backend {
            case .native: NativeEngine.shared.seek(to: t)
            case .youtube: YouTubeController.shared.seekBackend(to: t)
            case .soundcloud: SoundCloudPlayer.shared.seek(to: t)
            }
        }
        progress.elapsed = t
        publishNowPlaying()
    }

    func applySpeed() {
        NativeEngine.shared.applyRate()
        YouTubeController.shared.applyRate()
        publishNowPlaying()
    }

    /// El usuario está viendo otro vídeo en la pestaña YouTube.
    func suspendForBrowser() {
        guard let item = current else { return }
        wantsToPlay = false
        if item.kind == .youtube {
            loadedID = nil
        } else {
            pause()
        }
        isPlaying = false
        isBuffering = false
    }

    // MARK: - Temporizador de apagado

    func setSleepTimer(minutes: Int) {
        sleepAfterTrack = false
        sleepEnd = Date().addingTimeInterval(Double(minutes) * 60)
        AppState.shared.toast("La música se detendrá en \(minutes) min")
    }

    func sleepAtEndOfTrack() {
        sleepEnd = nil
        sleepAfterTrack = true
        AppState.shared.toast("La música se detendrá al acabar esta canción")
    }

    func cancelSleep() {
        sleepEnd = nil
        sleepAfterTrack = false
    }

    // MARK: - Motor

    private func backendHasLoaded(_ item: MediaItem) -> Bool {
        switch item.kind.backend {
        case .native: return NativeEngine.shared.loadedID == item.id
        case .youtube: return YouTubeController.shared.nativeID == item.ref
        case .soundcloud: return SoundCloudPlayer.shared.loadedID == item.id
        }
    }

    private func startCurrent(autoplay: Bool, at start: Double) {
        guard let item = current else { return }
        loadedID = item.id
        listened = 0
        wantsToPlay = autoplay
        counted = false
        progress.elapsed = start
        progress.duration = item.duration
        isPlaying = false
        isBuffering = autoplay
        notice = nil
        isError = false
        loadArtwork(for: item)
        if autoplay {
            library.addRecent(item)
            AudioRouter.shared.activate(.player)
        }

        let backend = item.kind.backend
        if backend != .native { NativeEngine.shared.stop() }
        if backend != .youtube { YouTubeController.shared.stopBackend() }
        if backend != .soundcloud { SoundCloudPlayer.shared.stop() }
        switch backend {
        case .native: NativeEngine.shared.load(item, autoplay: autoplay, startAt: start)
        case .youtube: YouTubeController.shared.loadSong(item, autoplay: autoplay, startAt: start)
        case .soundcloud: SoundCloudPlayer.shared.load(item, autoplay: autoplay, startAt: start)
        }
        if autoplay { keepAliveInBackground() }
        publishNowPlaying()
        saveSession()
        prepareUpcoming()
    }

    private func prepareUpcoming() {
        guard let item = current else { return }
        refreshSuggestions(for: item)
        if index + 1 < queue.count {
            let next = queue[index + 1]
            if next.kind.backend == .native && !next.isLive { NativeEngine.shared.preload(next) }
        }
    }

    private func advance(auto: Bool) {
        guard !queue.isEmpty else { return }
        if auto && sleepAfterTrack {
            sleepAfterTrack = false
            pause()
            return
        }
        if auto && repeatMode == .one {
            startCurrent(autoplay: true, at: 0)
            return
        }
        if index + 1 < queue.count {
            index += 1
            startCurrent(autoplay: true, at: 0)
            return
        }
        if repeatMode == .all {
            if shuffle { queue.shuffle() }
            index = 0
            startCurrent(autoplay: true, at: 0)
            return
        }
        // Fin de la cola: sigue con las sugeridas. Al pulsar Siguiente (pantalla bloqueada,
        // auriculares, CarPlay) siempre; al acabar sola, si la reproducción automática está activada.
        if autoRadio || !auto, let seed = current, !seed.isLive {
            continueWithSuggestions(play: true)
            return
        }
        pause()
        if auto { seek(to: 0) }
    }

    // MARK: - Sugeridas (según lo que suena)

    /// Calcula las sugeridas de la canción actual: al momento las del iPhone (mismo artista
    /// y género) y en cuanto llegan, las parecidas de YouTube Music.
    private func refreshSuggestions(for seed: MediaItem) {
        guard suggestionsSeed != seed.id else { return }
        suggestionsSeed = seed.id
        suggestionsTask?.cancel()
        suggestionsTask = nil
        afterSuggestions = nil
        suggestionsTitle = SuggestionMix.title(for: seed)
        guard !seed.isLive else {
            if !suggestions.isEmpty { suggestions = [] }
            return
        }
        let local = SuggestionMix.fromLibrary(like: seed)
        suggestions = freshSuggestions(local)
        let provider = suggestionProvider
        suggestionsTask = Task { @MainActor [weak self] in
            let online = await provider(seed)
            guard let self, !Task.isCancelled, self.suggestionsSeed == seed.id else { return }
            self.suggestions = self.freshSuggestions(SuggestionMix.merge(online: online, local: local))
            self.suggestionsTask = nil
            if let play = self.afterSuggestions {
                self.afterSuggestions = nil
                self.useSuggestions(play: play)
            }
        }
    }

    /// Lleva las sugeridas a la cola. play: true = pasa a la primera; false = solo las añade.
    private func continueWithSuggestions(play: Bool) {
        guard let seed = current, !seed.isLive else {
            if play { pause() }
            return
        }
        // Si no hubo suerte la última vez (sin conexión…), se vuelve a intentar.
        if suggestions.isEmpty && suggestionsTask == nil { suggestionsSeed = nil }
        refreshSuggestions(for: seed)
        if suggestionsTask != nil {
            afterSuggestions = play
            if play {
                notice = "Preparando canciones parecidas…"
                isError = false
                isBuffering = true
                keepAliveInBackground()
            }
            return
        }
        useSuggestions(play: play)
    }

    private func useSuggestions(play: Bool) {
        if notice == "Preparando canciones parecidas…" { notice = nil }
        let fresh = freshSuggestions(suggestions)
        guard !fresh.isEmpty else {
            if play {
                isBuffering = false
                pause()
            }
            return
        }
        suggestions = []
        queue += fresh
        original += fresh
        if play {
            index += 1
            startCurrent(autoplay: true, at: 0)
        } else {
            prepareUpcoming()
        }
    }

    /// Toca una sugerida: suena ya (después siguen las de la nueva canción).
    func playSuggestion(_ item: MediaItem) {
        guard current != nil else {
            play([item], from: suggestionsTitle)
            return
        }
        suggestions.removeAll { $0.id == item.id }
        let insertAt = index + 1
        queue.insert(item, at: insertAt)
        original.append(item)
        jump(to: insertAt)
    }

    /// Añade una sugerida al final de "A continuación".
    func queueSuggestion(_ item: MediaItem) {
        suggestions.removeAll { $0.id == item.id }
        addToQueue(item)
    }

    /// Sin repetidas: ni lo que ya está en la cola ni lo que el usuario ocultó.
    private func freshSuggestions(_ items: [MediaItem]) -> [MediaItem] {
        var seen = Set(queue.map(\.id))
        var result: [MediaItem] = []
        for item in items where !library.isHidden(item) && seen.insert(item.id).inserted {
            result.append(item)
        }
        return Array(result.prefix(30))
    }

    // MARK: - Avisos de los motores

    func backendState(_ backend: Backend, id: String, playing: Bool, buffering: Bool) {
        guard id == loadedID, current?.kind.backend == backend else { return }
        let was = isPlaying
        isPlaying = playing
        isBuffering = buffering && !playing
        if playing {
            if !isError { notice = nil }
            isError = false
            notice = nil
            failures = 0
            endBackgroundTask()
        }
        if playing != was { publishNowPlaying() }
    }

    func backendTime(_ backend: Backend, id: String, elapsed: Double, duration: Double) {
        guard id == loadedID, current?.kind.backend == backend else { return }
        if abs(progress.elapsed - elapsed) > 0.2 { progress.elapsed = elapsed }
        if duration > 0, duration.isFinite, abs(progress.duration - duration) > 0.5 { progress.duration = duration }
    }

    func backendFinished(_ backend: Backend, id: String) {
        guard id == loadedID, current?.kind.backend == backend else { return }
        keepAliveInBackground()
        advance(auto: true)
    }

    func backendFailed(_ backend: Backend, id: String, message: String) {
        guard id == loadedID, current?.kind.backend == backend, !isError else { return }
        isPlaying = false
        wantsToPlay = false
        isBuffering = false
        notice = message
        isError = true
        failures += 1
        publishNowPlaying()
        // YouTube pide iniciar sesión: fallarían todas, no se pasa a la siguiente.
        if backend == .youtube && YouTubeController.shared.needsSignIn { return }
        // Canción no disponible: pasa a la siguiente (sin bucles si fallan todas).
        guard failures < 4, index + 1 < queue.count else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.loadedID == id, self.isError else { return }
            self.index += 1
            self.startCurrent(autoplay: true, at: 0)
        }
    }

    // MARK: - Aleatorio (de verdad: sin repetir hasta acabar la lista)

    private func shuffleChanged(from old: Bool) {
        defaults.set(shuffle, forKey: "shuffle")
        guard !changingShuffle, old != shuffle, let cur = current else { return }
        if shuffle {
            var rest = original
            if let pos = rest.firstIndex(where: { $0.id == cur.id }) { rest.remove(at: pos) }
            queue = [cur] + rest.shuffled()
            index = 0
        } else {
            queue = original
            index = original.firstIndex(where: { $0.id == cur.id }) ?? 0
        }
        prepareUpcoming()
    }

    // MARK: - Carátula

    private func loadArtwork(for item: MediaItem) {
        guard artworkFor != item.id else { return }
        artworkFor = item.id
        artwork = nil
        Task { @MainActor [weak self] in
            let image = await ArtworkLoader.image(for: item)
            guard let self, self.artworkFor == item.id else { return }
            self.artwork = image
            self.publishNowPlaying()
        }
    }

    // MARK: - Pantalla de bloqueo / CarPlay

    func publishNowPlaying() {
        guard AudioRouter.shared.active == .player, let item = current else { return }
        // Con YouTube el audio sale de WebKit: la app reproduce silencio para conservar los controles.
        NowPlayingAnchor.shared.setActive(isPlaying && item.kind.backend == .youtube)
        AudioRouter.shared.refreshFeedback()
        lastPublish = Date()
        let rate = item.isLive ? 1 : Double(AudioEffects.shared.speed)
        NowPlaying.publish(title: item.title,
                           artist: item.artist,
                           album: item.album,
                           duration: item.isLive ? 0 : duration,
                           elapsed: elapsed,
                           isPlaying: isPlaying,
                           artwork: artwork,
                           isLive: item.isLive,
                           rate: rate)
    }

    // MARK: - Reloj

    private func tick() {
        let now = Date()
        if isPlaying, let item = current, AudioRouter.shared.active == .player {
            listened += 0.5
            library.addListening(0.5, for: item)
            if !counted && (listened >= 30 || (item.duration > 0 && listened >= item.duration * 0.5)) {
                counted = true
                library.countPlay(item)
            }
        }
        if let end = sleepEnd, now >= end {
            sleepEnd = nil
            pause()
            AppState.shared.toast("Temporizador: música en pausa")
        }
        // En pausa no cambia nada: la sesión ya se guardó al pausar.
        if isPlaying, current != nil, now.timeIntervalSince(lastSessionSave) > 10 { saveSession() }
        if now.timeIntervalSince(lastStatsSave) > 20 {
            lastStatsSave = now
            library.saveStatsIfNeeded()
        }
        if isPlaying, now.timeIntervalSince(lastPublish) > 6 { publishNowPlaying() }
    }

    // MARK: - Sesión (se recupera la última canción al abrir la app)

    private func saveSession() {
        lastSessionSave = Date()
        guard current != nil else {
            defaults.removeObject(forKey: "playerSession")
            return
        }
        let s = Session(queue: Array(queue.prefix(400)), original: Array(original.prefix(400)),
                        index: min(index, 399), context: context, elapsed: elapsed)
        defaults.set(try? JSONEncoder().encode(s), forKey: "playerSession")
    }

    private func restoreSession() {
        guard let data = defaults.data(forKey: "playerSession"),
              let s = try? JSONDecoder().decode(Session.self, from: data),
              s.queue.indices.contains(s.index) else { return }
        queue = s.queue
        original = s.original.isEmpty ? s.queue : s.original
        index = s.index
        context = s.context
        let item = s.queue[s.index]
        progress.elapsed = item.isLive ? 0 : s.elapsed
        progress.duration = item.duration
        loadArtwork(for: item)
    }

    /// Al arrancar: deja preparado el reproductor de YouTube con la última canción
    /// (en pausa y sin sonido) para que la primera reproducción sea inmediata.
    func warmUpAfterLaunch() {
        if let item = current, item.kind == .youtube {
            YouTubeController.shared.prewarm(videoID: item.ref, startAt: elapsed)
        } else if let recent = library.recent.first(where: { $0.kind == .youtube }) {
            YouTubeController.shared.prewarm(videoID: recent.ref, startAt: 0)
        }
    }

    // MARK: - Segundo plano

    /// Pide a iOS unos segundos extra para cambiar de canción con la pantalla bloqueada
    /// (los reproductores web necesitan tiempo para cargar la siguiente).
    private func keepAliveInBackground() {
        guard UIApplication.shared.applicationState == .background else { return }
        endBackgroundTask()
        let task = UIApplication.shared.beginBackgroundTask(withName: "NextTrack") { [weak self] in
            self?.endBackgroundTask()
        }
        backgroundTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in
            guard let self, self.backgroundTask == task else { return }
            self.endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    @objc private func willResignActive() {
        saveSession()
        library.saveNow()
    }

    /// Si se desconectan los auriculares o el coche, se pausa (no debe seguir por el altavoz).
    @objc private func routeChanged(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
        DispatchQueue.main.async {
            if AudioRouter.shared.active == .player && self.isPlaying { self.pause() }
        }
    }
}

/// Canciones parecidas para la radio automática (radio de YouTube Music).
enum RadioMix {
    static func related(to seed: MediaItem) async -> [MediaItem] {
        var videoID: String?
        if seed.kind == .youtube {
            videoID = seed.ref
        } else if !seed.isLive {
            let q = "\(seed.title) \(seed.artist)".trimmingCharacters(in: .whitespaces)
            videoID = try? await YouTubeSearch.musicSongs(q).first?.id
        }
        guard let id = videoID, let songs = try? await YouTubeSearch.radio(for: id) else { return [] }
        return MediaItem.list(songs.filter { $0.id != id && $0.id != seed.ref })
    }
}
