import Foundation
import AVFoundation

/// El DJ de Unlimited: una sesión sin fin elegida para ti. Parte de lo que has escuchado hace poco
/// (pesa más cuanto más reciente) y de lo que te gusta, mezcla canciones nuevas con alguna de tus
/// favoritas cada pocas, aprende de lo que saltas mientras suena y explica por qué pone cada canción.
/// Si quieres, habla entre canciones (bajando un momento la música).
final class DJ: ObservableObject {
    static let shared = DJ(library: .shared, stats: .shared, defaults: .standard)

    enum Mood: String, CaseIterable, Identifiable {
        case familiar, balanced, discover
        var id: String { rawValue }
        var title: String {
            switch self {
            case .familiar: return "Lo de siempre"
            case .balanced: return "Equilibrado"
            case .discover: return "Descubrir"
            }
        }
        var icon: String {
            switch self {
            case .familiar: return "heart.fill"
            case .balanced: return "dial.medium.fill"
            case .discover: return "sparkles"
            }
        }
        /// Cada cuántas canciones suena una que ya conoces.
        var familiarEvery: Int {
            switch self {
            case .familiar: return 2
            case .balanced: return 4
            case .discover: return 8
            }
        }
        var spoken: String {
            switch self {
            case .familiar: return "tus canciones de siempre y alguna parecida"
            case .balanced: return "una mezcla de lo que te gusta y cosas nuevas"
            case .discover: return "música nueva para ti"
            }
        }
    }

    enum Kind: String, Codable { case favorite, discovery }

    /// Una canción de partida y por qué.
    struct Seed: Equatable {
        let song: YouTubeSong
        let why: String
    }

    /// Una canción que pone el DJ y por qué.
    struct Pick: Identifiable, Equatable {
        var id: String { song.id }
        let song: YouTubeSong
        let reason: String
        let kind: Kind
    }

    /// Algo que escuchaste (con lo que sabemos de ello).
    struct Listen: Equatable {
        let song: YouTubeSong
        var plays: Int
        var skips: Int
        var last: Date
        var liked: Bool
    }

    @Published private(set) var isOn = false
    @Published private(set) var isLoading = false
    /// Lo que ha elegido en esta sesión, en orden.
    @Published private(set) var picks: [Pick] = []
    @Published private(set) var message: String?
    @Published var mood: Mood { didSet { defaults.set(mood.rawValue, forKey: "dj.mood") } }
    @Published var voice: Bool { didSet { defaults.set(voice, forKey: "dj.voice") } }

    private let library: YouTubeLibrary
    private let stats: ListeningStats
    private let defaults: UserDefaults
    /// Se puede cambiar en las pruebas.
    var radio: (String) async throws -> [YouTubeSong] = { try await YouTubeSearch.radio(for: $0) }
    /// Saltos de cada canción cuando la puso el DJ (para saber si la saltaste después).
    private var skipsWhenServed: [String: Int] = [:]
    private var lastSpokenID: String?
    private var spokenCount = 0
    private lazy var speaker = DJVoice()

    init(library: YouTubeLibrary, stats: ListeningStats, defaults: UserDefaults) {
        self.library = library
        self.stats = stats
        self.defaults = defaults
        mood = Mood(rawValue: defaults.string(forKey: "dj.mood") ?? "") ?? .balanced
        voice = defaults.bool(forKey: "dj.voice")
    }

    /// ¿Hay de dónde sacar tus gustos?
    var hasTaste: Bool { !library.favorites.isEmpty || !library.recent.isEmpty || !stats.entries.isEmpty }

    func reason(for id: String?) -> String? {
        guard let id else { return nil }
        return picks.last { $0.song.id == id }?.reason
    }

    // MARK: - Sesión

    @MainActor
    func start(mood newMood: Mood? = nil) async {
        if let newMood { mood = newMood }
        guard !isLoading else { return }
        guard hasTaste else {
            message = "Escucha unas canciones o marca ♥ y el DJ sabrá qué ponerte"
            return
        }
        isLoading = true
        message = nil
        defer { isLoading = false }
        picks = []
        skipsWhenServed = [:]
        spokenCount = 0
        lastSpokenID = nil
        let batch = await nextBatch(session: [], avoidArtists: [])
        guard !batch.isEmpty else {
            message = "Unlimited no respondió. Revisa tu conexión e inténtalo otra vez."
            return
        }
        serve(batch)
        let player = YouTubePlayer.shared
        player.onFeedReplaced = nil
        player.play(batch.map(\.song), startAt: 0, radio: true, feed: { [weak self] in
            await self?.more() ?? []
        })
        player.onFeedReplaced = { [weak self] in
            Task { @MainActor in self?.stopped() }
        }
        isOn = true
        Log.add("DJ: \(mood.title), \(batch.count) canciones")
    }

    /// Cambia el rumbo sin cortar lo que suena: lo que viene después se elige de nuevo.
    @MainActor
    func retune(_ newMood: Mood) async {
        mood = newMood
        guard isOn, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let (session, skipped) = sessionTaste()
        let batch = await nextBatch(session: session, avoidArtists: skipped)
        guard !batch.isEmpty else { return }
        let player = YouTubePlayer.shared
        let playedIDs = Set(player.queue.prefix(player.index + 1).map(\.id))
        picks = picks.filter { playedIDs.contains($0.song.id) }
        serve(batch)
        player.replaceUpcoming(batch.map(\.song))
        player.announce("DJ: \(newMood.title)")
        if voice { speak("Listo, cambiamos el plan: ahora vamos con \(newMood.spoken).") }
    }

    func stop() {
        guard isOn else { return }
        // Lo que suena sigue sonando; solo deja de elegir el DJ (vuelve la radio normal).
        YouTubePlayer.shared.dropFeed()
        stopped()
    }

    private func stopped() {
        guard isOn else { return }
        isOn = false
        speaker.stop()
        YouTubePlayer.shared.duck(100)
        Log.add("DJ apagado")
    }

    /// El reproductor pide más: otra tanda, teniendo en cuenta lo que ha pasado en la sesión.
    @MainActor
    private func more() async -> [YouTubeSong] {
        guard isOn else { return [] }
        let (session, skipped) = sessionTaste()
        let batch = await nextBatch(session: session, avoidArtists: skipped)
        serve(batch)
        return batch.map(\.song)
    }

    private func serve(_ batch: [Pick]) {
        for pick in batch { skipsWhenServed[pick.song.id] = stats.entries[pick.song.id]?.skips ?? 0 }
        picks.append(contentsOf: batch)
    }

    /// Lo que te está gustando en esta sesión (sonó y no la saltaste) y los artistas que saltaste.
    private func sessionTaste() -> ([YouTubeSong], Set<String>) {
        let player = YouTubePlayer.shared
        let played = player.queue.prefix(max(player.index + 1, 0))
        var kept: [YouTubeSong] = []
        var skipped = Set<String>()
        for song in played {
            guard let before = skipsWhenServed[song.id] else { continue }
            if (stats.entries[song.id]?.skips ?? 0) > before {
                if !song.artist.isEmpty { skipped.insert(song.artist.lowercased()) }
            } else {
                kept.append(song)
            }
        }
        return (Array(kept.reversed()), skipped)
    }

    @MainActor
    private func nextBatch(session: [YouTubeSong], avoidArtists: Set<String>) async -> [Pick] {
        let now = Date()
        let listens = Self.listens(entries: Array(stats.entries.values), favorites: library.favorites,
                                   recent: library.recent, now: now)
        let unwanted = stats.unwanted
        let seeds = Self.seeds(listens: listens, session: session, unwanted: unwanted, now: now)
        guard !seeds.isEmpty else { return [] }
        let fetch = radio
        var radios: [[YouTubeSong]] = Array(repeating: [], count: seeds.count)
        await withTaskGroup(of: (Int, [YouTubeSong]).self) { group in
            for (i, seed) in seeds.enumerated() {
                group.addTask { (i, (try? await fetch(seed.song.id)) ?? []) }
            }
            for await (i, songs) in group { radios[i] = songs }
        }
        let alreadyServed = Set(picks.map(\.song.id))
        let familiar = Self.familiar(listens: listens, unwanted: unwanted.union(alreadyServed), now: now).shuffled()
        let recentlyHeard = Set(listens.filter { now.timeIntervalSince($0.last) < 6 * 3600 }.map(\.song.id))
        return Self.mix(radios: radios, seeds: seeds, familiar: familiar, mood: mood,
                        exclude: unwanted.union(alreadyServed).union(recentlyHeard).union(library.favorites.map(\.id)),
                        avoidArtists: avoidArtists)
    }

    // MARK: - Voz

    /// Lo dice el DJ cuando empieza a sonar una de sus canciones (no todas: la primera y cada pocas).
    func songStarted(_ song: YouTubeSong) {
        guard isOn, voice, song.id != lastSpokenID, let pick = picks.last(where: { $0.song.id == song.id }) else { return }
        spokenCount += 1
        guard spokenCount == 1 || spokenCount % 3 == 0 else { return }
        lastSpokenID = song.id
        speak(Self.line(for: pick, first: spokenCount == 1, mood: mood, variant: spokenCount))
    }


    private func speak(_ text: String) {
        let player = YouTubePlayer.shared
        player.duck(28)
        speaker.say(text) { player.duck(100) }
    }

    static func line(for pick: Pick, first: Bool, mood: Mood, variant: Int) -> String {
        let song = pick.song.artist.isEmpty ? "«\(pick.song.title)»" : "«\(pick.song.title)», de \(pick.song.artist)"
        if first { return "¡Hola! ¿Qué más? Soy tu DJ. Hoy te tengo \(mood.spoken). Arrancamos con \(song)." }
        let openers = ["Bueno, seguimos con", "Uy, esta te va a encantar:", "Ahora sí, suena", "Pilas con esta:",
                       "Qué belleza, viene"]
        let opener = openers[abs(variant) % openers.count]
        return "\(pick.reason). \(opener) \(song)."
    }

    // MARK: - Cómo elige (sin efectos, para las pruebas)

    /// Todo lo escuchado, con fecha: estadísticas, recientes y favoritas.
    static func listens(entries: [ListeningStats.Entry], favorites: [YouTubeSong], recent: [YouTubeSong], now: Date) -> [Listen] {
        let liked = Set(favorites.map(\.id))
        var byID: [String: Listen] = [:]
        for entry in entries {
            byID[entry.song.id] = Listen(song: entry.song, plays: entry.plays, skips: entry.skips, last: entry.last,
                                         liked: liked.contains(entry.song.id))
        }
        // Recientes que no estén en las estadísticas: más antiguas cuanto más abajo.
        for (i, song) in recent.enumerated() where byID[song.id] == nil {
            byID[song.id] = Listen(song: song, plays: 1, skips: 0, last: now.addingTimeInterval(-Double(i + 1) * 3600),
                                   liked: liked.contains(song.id))
        }
        for song in favorites where byID[song.id] == nil {
            byID[song.id] = Listen(song: song, plays: 0, skips: 0, last: .distantPast, liked: true)
        }
        return Array(byID.values)
    }

    /// Cuánto pesa una canción como punto de partida: lo reciente pesa mucho (y se va apagando en
    /// unos días) y lo que te gusta o repites suma. Lo que saltas resta.
    static func score(_ listen: Listen, now: Date) -> Double {
        let hours = max(now.timeIntervalSince(listen.last) / 3600, 0)
        let recency = listen.last == .distantPast ? 0 : pow(0.5, hours / 36)
        let repeats = min(Double(max(listen.plays - listen.skips * 2, 0)), 10) * 0.15
        return recency * 2 + (listen.liked ? 1.5 : 0) + repeats - Double(listen.skips) * 0.3
    }

    static func why(_ listen: Listen, now: Date) -> String {
        let hours = now.timeIntervalSince(listen.last) / 3600
        if listen.last != .distantPast, hours < 3 { return "Porque escuchaste «\(listen.song.title)» hace un rato" }
        if listen.last != .distantPast, hours < 24 { return "Porque hoy escuchaste «\(listen.song.title)»" }
        if listen.last != .distantPast, hours < 72 { return "Porque escuchaste «\(listen.song.title)» estos días" }
        if listen.liked { return "Porque te gusta «\(listen.song.title)»" }
        if !listen.song.artist.isEmpty { return "Porque escuchas a \(listen.song.artist)" }
        return "Porque escuchaste «\(listen.song.title)»"
    }

    /// Canciones de partida: primero lo que te está gustando en la sesión, luego lo que más puntúa;
    /// como mucho una por artista, para que haya variedad.
    static func seeds(listens: [Listen], session: [YouTubeSong], unwanted: Set<String>, now: Date, limit: Int = 5) -> [Seed] {
        var result: [Seed] = []
        var artists = Set<String>()
        var ids = Set<String>()
        func take(_ song: YouTubeSong, _ why: String) {
            let artist = song.artist.lowercased()
            guard result.count < limit, !unwanted.contains(song.id), ids.insert(song.id).inserted,
                  artist.isEmpty || artists.insert(artist).inserted else { return }
            result.append(Seed(song: song, why: why))
        }
        for song in session.prefix(2) { take(song, "Porque te está gustando «\(song.title)»") }
        let ranked = listens
            .filter { $0.skips < 2 || $0.skips * 2 < $0.plays }
            .sorted { (score($0, now: now), $0.song.id) > (score($1, now: now), $1.song.id) }
        for listen in ranked { take(listen.song, why(listen, now: now)) }
        return result
    }

    /// Las que ya conoces y te gustan, para intercalar (no las que sonaron hace menos de 6 horas).
    static func familiar(listens: [Listen], unwanted: Set<String>, now: Date) -> [Pick] {
        listens
            .filter { !unwanted.contains($0.song.id) && now.timeIntervalSince($0.last) > 6 * 3600 }
            .filter { $0.liked || ($0.plays >= 3 && $0.plays > $0.skips * 3) }
            .sorted { (score($0, now: now), $0.song.id) > (score($1, now: now), $1.song.id) }
            .prefix(30)
            .map { Pick(song: $0.song, reason: $0.liked ? "Una de tus favoritas" : "De las que más escuchas", kind: .favorite) }
    }

    /// Mezcla las radios de cada semilla por turnos con una conocida cada `mood.familiarEvery`
    /// canciones; sin repetir, como mucho dos por artista y sin el mismo artista dos veces seguidas.
    static func mix(radios: [[YouTubeSong]], seeds: [Seed], familiar: [Pick], mood: Mood,
                    exclude: Set<String>, avoidArtists: Set<String> = [], limit: Int = 16) -> [Pick] {
        var result: [Pick] = []
        var used = Set<String>()
        var perArtist: [String: Int] = [:]
        var cursors = Array(repeating: 0, count: radios.count)
        var turn = 0
        var familiarAt = 0

        func artist(_ song: YouTubeSong) -> String { song.artist.lowercased() }
        /// Las conocidas (favoritas) no pasan por `exclude`: eso es para que no se cuelen como «nuevas».
        func fits(_ song: YouTubeSong, strict: Bool, known: Bool = false) -> Bool {
            guard !used.contains(song.id), known || !exclude.contains(song.id) else { return false }
            guard strict else { return true }
            let name = artist(song)
            if name.isEmpty { return true }
            return !avoidArtists.contains(name) && perArtist[name, default: 0] < 2
                && name != result.last.map({ artist($0.song) })
        }
        func add(_ pick: Pick) {
            used.insert(pick.song.id)
            let name = artist(pick.song)
            if !name.isEmpty { perArtist[name, default: 0] += 1 }
            result.append(pick)
        }
        func nextFamiliar(strict: Bool) -> Pick? {
            while familiarAt < familiar.count {
                let pick = familiar[familiarAt]
                if used.contains(pick.song.id) { familiarAt += 1; continue }
                if fits(pick.song, strict: strict, known: true) { familiarAt += 1; return pick }
                return nil
            }
            return nil
        }
        func nextDiscovery(strict: Bool) -> Pick? {
            guard !radios.isEmpty else { return nil }
            for step in 0..<radios.count {
                let i = (turn + step) % radios.count
                // Lo ya usado o repetido se descarta; lo que no encaja ahora se deja para luego.
                while cursors[i] < radios[i].count,
                      used.contains(radios[i][cursors[i]].id) || exclude.contains(radios[i][cursors[i]].id) { cursors[i] += 1 }
                var j = cursors[i]
                while j < radios[i].count {
                    let song = radios[i][j]
                    if fits(song, strict: strict) {
                        if j == cursors[i] { cursors[i] += 1 }
                        turn = i + 1
                        let why = seeds.indices.contains(i) ? seeds[i].why : "Te puede gustar"
                        return Pick(song: song, reason: why, kind: .discovery)
                    }
                    j += 1
                }
            }
            return nil
        }

        while result.count < limit {
            if (result.count + 1) % mood.familiarEvery == 0, let pick = nextFamiliar(strict: true) {
                add(pick)
            } else if let pick = nextDiscovery(strict: true) ?? nextFamiliar(strict: true) ?? nextDiscovery(strict: false) {
                add(pick)
            } else {
                break
            }
        }
        return result
    }
}

/// La voz del DJ (la del sistema, en español). Avisa al acabar para volver a subir la música.
/// La voz del DJ: una mujer colombiana. Elige, entre las voces instaladas en el iPhone, la de español
/// de Colombia (si no hay, la latina más parecida), femenina y de la mejor calidad, y habla frase a
/// frase con pausas cortas, como alguien que presenta en la radio.
final class DJVoice: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private var done: (() -> Void)?
    private var pending = 0

    /// Lo que importa de una voz para elegirla (sin AVFoundation, para las pruebas).
    struct Candidate: Equatable {
        let identifier: String
        let name: String
        let language: String
        /// nil = no se sabe.
        let female: Bool?
        /// 0 normal, 1 mejorada, 2 premium.
        let quality: Int
    }

    override init() {
        super.init()
        synth.delegate = self
    }

    // MARK: Elegir la voz

    /// Puntos de una voz: manda el acento (Colombia, luego Latinoamérica, luego España), después que
    /// sea de mujer y luego la calidad. Las voces "de efectos" (Eddy, Flo, Grandma…) quedan al final.
    static func rank(_ voice: Candidate) -> Int? {
        let language = voice.language.replacingOccurrences(of: "_", with: "-").lowercased()
        guard language.hasPrefix("es") else { return nil }
        let region = language.split(separator: "-").dropFirst().first.map(String.init) ?? ""
        var score: Int
        switch region {
        case "co": score = 1000
        case "us": score = 520
        case "mx": score = 510
        case "419", "ve", "ec", "pe", "pa", "cr", "ar", "cl", "uy", "bo", "py", "gt", "hn", "sv", "ni", "do", "pr", "cu":
            score = 500
        case "es": score = 200
        default: score = 100
        }
        switch voice.female {
        case true?: score += 300
        case false?: score -= 300
        case nil: break
        }
        score += min(max(voice.quality, 0), 2) * 150
        let id = voice.identifier.lowercased()
        if id.contains("eloquence") || id.contains("speech.synthesis.voice") { score -= 400 }
        return score
    }

    static func best(_ voices: [Candidate]) -> Candidate? {
        voices.compactMap { voice in rank(voice).map { (voice, $0) } }
            .max { a, b in a.1 != b.1 ? a.1 < b.1 : a.0.identifier > b.0.identifier }?.0
    }

    static func candidates() -> [Candidate] {
        AVSpeechSynthesisVoice.speechVoices().map { voice in
            let quality: Int
            if #available(iOS 16.0, *), voice.quality == .premium {
                quality = 2
            } else {
                quality = voice.quality == .enhanced ? 1 : 0
            }
            let female: Bool? = voice.gender == .female ? true : voice.gender == .male ? false : nil
            return Candidate(identifier: voice.identifier, name: voice.name, language: voice.language,
                             female: female, quality: quality)
        }
    }

    /// La voz que usará el DJ en este iPhone.
    static var chosen: Candidate? { best(candidates()) }

    /// "Soledad · Colombia · mejorada", para mostrarlo en la pantalla del DJ.
    static func describe(_ voice: Candidate?) -> String {
        guard let voice else { return "Sin voz en español instalada" }
        let region = voice.language.replacingOccurrences(of: "_", with: "-").split(separator: "-").dropFirst().first.map(String.init) ?? ""
        let country = Locale(identifier: "es").localizedString(forRegionCode: region.uppercased()) ?? region
        let quality = ["", " · mejorada", " · premium"][min(max(voice.quality, 0), 2)]
        return "\(voice.name) · \(country)\(quality)"
    }

    /// Si conviene sugerir descargar una voz mejor (no es de Colombia o es la básica).
    static func canImprove(_ voice: Candidate?) -> Bool {
        guard let voice else { return true }
        return !voice.language.lowercased().hasSuffix("co") || voice.quality == 0 || voice.female == false
    }

    // MARK: Hablar

    /// Parte el texto en frases para decirlas con una pausa corta entre ellas.
    static func phrases(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if ".:!?".contains(character) {
                let phrase = current.trimmingCharacters(in: .whitespaces)
                if !phrase.isEmpty { parts.append(phrase) }
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { parts.append(rest) }
        return parts
    }

    func say(_ text: String, then: @escaping () -> Void) {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        done = then
        let chosen = Self.chosen
        let voice = chosen.flatMap { AVSpeechSynthesisVoice(identifier: $0.identifier) }
            ?? AVSpeechSynthesisVoice(language: "es-CO") ?? AVSpeechSynthesisVoice(language: "es-MX")
        let natural = (chosen?.quality ?? 0) > 0
        let phrases = Self.phrases(text)
        pending = phrases.count
        for (i, phrase) in phrases.enumerated() {
            let utterance = AVSpeechUtterance(string: phrase)
            utterance.voice = voice
            // Un pelín más pausada que la de serie y con un tono algo más alegre en la voz básica;
            // las mejoradas ya suenan naturales tal cual.
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate * (natural ? 0.98 : 0.95)
            utterance.pitchMultiplier = natural ? 1.0 : 1.06
            utterance.volume = 0.95
            utterance.preUtteranceDelay = i == 0 ? 0.35 : 0
            utterance.postUtteranceDelay = i == phrases.count - 1 ? 0.15 : 0.22
            synth.speak(utterance)
        }
        if phrases.isEmpty { finish() }
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        finish()
    }

    private func finish() {
        pending = 0
        let action = done
        done = nil
        DispatchQueue.main.async { action?() }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        pending -= 1
        if pending <= 0 { finish() }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { finish() }
}
