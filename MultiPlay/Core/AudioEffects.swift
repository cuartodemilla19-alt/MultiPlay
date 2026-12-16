import Foundation

struct EQPreset: Codable, Identifiable, Hashable {
    var name: String
    var gains: [Float]
    var preamp: Float
    var id: String { name }
}

/// Ajustes de sonido: ecualizador de 10 bandas, preamplificador, limitador,
/// balance, mono y velocidad. Se guardan entre sesiones.
final class AudioEffects: ObservableObject {
    static let shared = AudioEffects()

    static let frequencies: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let bandLabels = ["31", "62", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]
    static let maxGain: Float = 12
    static let speeds: [Float] = [0.5, 0.75, 0.9, 1.0, 1.1, 1.25, 1.5, 2.0]

    static let builtInPresets: [EQPreset] = [
        EQPreset(name: "Plano", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], preamp: 0),
        EQPreset(name: "Más graves", gains: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0], preamp: -3),
        EQPreset(name: "Menos graves", gains: [-6, -5, -3, -1, 0, 0, 0, 0, 0, 0], preamp: 0),
        EQPreset(name: "Más agudos", gains: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6], preamp: -3),
        EQPreset(name: "Voces", gains: [-2, -2, -1, 0, 2, 4, 4, 3, 1, 0], preamp: -2),
        EQPreset(name: "Pop", gains: [-1, 0, 2, 3, 4, 3, 1, 0, -1, -1], preamp: -2),
        EQPreset(name: "Rock", gains: [5, 4, 2, 0, -1, -1, 1, 3, 4, 5], preamp: -3),
        EQPreset(name: "Reguetón", gains: [6, 5, 3, 0, -1, 0, 1, 2, 3, 3], preamp: -3),
        EQPreset(name: "Electrónica", gains: [6, 5, 2, 0, -1, 0, 1, 3, 4, 5], preamp: -3),
        EQPreset(name: "Hip hop", gains: [6, 5, 2, 3, -1, -1, 1, 0, 2, 3], preamp: -3),
        EQPreset(name: "Acústica", gains: [3, 3, 2, 1, 1, 1, 2, 3, 3, 2], preamp: -2),
        EQPreset(name: "Clásica", gains: [4, 3, 2, 1, -1, -1, 0, 2, 3, 4], preamp: -2),
        EQPreset(name: "Jazz", gains: [3, 2, 1, 2, -1, -1, 0, 1, 2, 3], preamp: -2),
        EQPreset(name: "Coche", gains: [4, 3, 2, 0, -1, 0, 1, 2, 3, 2], preamp: -2),
        EQPreset(name: "Auriculares", gains: [3, 2, 0, -1, -1, 0, 1, 2, 3, 3], preamp: -2),
        EQPreset(name: "Altavoz del iPhone", gains: [-6, -4, -2, 0, 2, 3, 3, 2, 1, 0], preamp: 0),
        EQPreset(name: "Volumen bajo (noche)", gains: [5, 4, 2, 0, 0, 0, 0, 2, 3, 4], preamp: -2),
        EQPreset(name: "Voz hablada", gains: [-4, -3, -1, 1, 3, 4, 3, 1, -1, -3], preamp: 0)
    ]

    @Published var enabled: Bool { didSet { changed() } }
    @Published var gains: [Float] { didSet { changed() } }
    @Published var preamp: Float { didSet { changed() } }
    @Published var balance: Float { didSet { changed() } }
    @Published var mono: Bool { didSet { changed() } }
    @Published var limiter: Bool { didSet { changed() } }
    @Published var speed: Float { didSet { speedChanged() } }
    /// Ecualizador también en YouTube (experimental, se procesa dentro de la página).
    @Published var webEQ: Bool { didSet { changed() } }
    @Published var presetName: String { didSet { save() } }
    @Published private(set) var customPresets: [EQPreset]

    private let defaults = UserDefaults.standard
    private var webWork: DispatchWorkItem?

    private init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: "eqEnabled") as? Bool ?? false
        let saved = (d.array(forKey: "eqGains") as? [Double])?.map { Float($0) } ?? []
        gains = saved.count == 10 ? saved : Array(repeating: 0, count: 10)
        preamp = d.object(forKey: "eqPreamp") as? Float ?? 0
        balance = d.object(forKey: "eqBalance") as? Float ?? 0
        mono = d.bool(forKey: "eqMono")
        limiter = d.object(forKey: "eqLimiter") as? Bool ?? true
        speed = d.object(forKey: "playSpeed") as? Float ?? 1
        webEQ = d.bool(forKey: "eqWeb")
        presetName = d.string(forKey: "eqPreset") ?? "Plano"
        if let data = d.data(forKey: "eqCustom"),
           let list = try? JSONDecoder().decode([EQPreset].self, from: data) {
            customPresets = list
        } else {
            customPresets = []
        }
        pushToDSP()
    }

    var allPresets: [EQPreset] { Self.builtInPresets + customPresets }
    var isFlat: Bool { gains.allSatisfy { abs($0) < 0.05 } && abs(preamp) < 0.05 }

    /// ¿Está modificando el sonido ahora mismo?
    var isActive: Bool { (enabled && !isFlat) || mono || abs(balance) > 0.01 }

    func apply(_ preset: EQPreset) {
        gains = preset.gains.count == 10 ? preset.gains : Array(repeating: 0, count: 10)
        preamp = preset.preamp
        presetName = preset.name
        if !enabled { enabled = true }
    }

    func setGain(_ value: Float, band: Int) {
        guard gains.indices.contains(band) else { return }
        gains[band] = min(max(value, -Self.maxGain), Self.maxGain)
        presetName = "Personalizado"
    }

    func saveCurrent(as name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        customPresets.removeAll { $0.name == clean }
        customPresets.append(EQPreset(name: clean, gains: gains, preamp: preamp))
        presetName = clean
        save()
    }

    func deletePreset(_ preset: EQPreset) {
        customPresets.removeAll { $0.name == preset.name }
        save()
    }

    func reset() {
        apply(Self.builtInPresets[0])
        balance = 0
        mono = false
        limiter = true
    }

    // MARK: - Aplicación

    private func changed() {
        pushToDSP()
        save()
        scheduleWebUpdate()
    }

    private func speedChanged() {
        save()
        Player.shared.applySpeed()
    }

    private func pushToDSP() {
        DSPParams.shared.set(enabled: enabled, gains: gains, preamp: preamp,
                             balance: balance, mono: mono, limiter: limiter)
    }

    private func scheduleWebUpdate() {
        webWork?.cancel()
        let work = DispatchWorkItem { YouTubeController.shared.applyWebEQ() }
        webWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    /// Ajustes para el ecualizador dentro de la página de YouTube (nil = sin procesar).
    var webSettingsJSON: String? {
        guard webEQ, enabled, !isFlat else { return nil }
        let g = gains.map { String(format: "%.2f", $0) }.joined(separator: ",")
        return "{\"gains\":[\(g)],\"pre\":\(String(format: "%.2f", preamp))}"
    }

    private func save() {
        defaults.set(enabled, forKey: "eqEnabled")
        defaults.set(gains.map { Double($0) }, forKey: "eqGains")
        defaults.set(preamp, forKey: "eqPreamp")
        defaults.set(balance, forKey: "eqBalance")
        defaults.set(mono, forKey: "eqMono")
        defaults.set(limiter, forKey: "eqLimiter")
        defaults.set(speed, forKey: "playSpeed")
        defaults.set(webEQ, forKey: "eqWeb")
        defaults.set(presetName, forKey: "eqPreset")
        defaults.set(try? JSONEncoder().encode(customPresets), forKey: "eqCustom")
    }
}
