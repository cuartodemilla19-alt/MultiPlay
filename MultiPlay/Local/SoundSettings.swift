import Foundation

struct EQPreset: Identifiable, Hashable {
    let name: String
    let gains: [Float]
    let preamp: Float
    var id: String { name }
}

/// Ecualizador de 10 bandas para tu música guardada (se procesa dentro del reproductor, EQTap).
/// Se guarda entre sesiones.
final class SoundSettings: ObservableObject {
    static let shared = SoundSettings()

    static let bandLabels = ["31", "62", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]
    static let maxGain: Float = 12

    static let presets: [EQPreset] = [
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
        EQPreset(name: "Noche (volumen bajo)", gains: [5, 4, 2, 0, 0, 0, 0, 2, 3, 4], preamp: -2)
    ]

    @Published var enabled: Bool { didSet { changed() } }
    @Published private(set) var gains: [Float]
    @Published private(set) var preamp: Float
    @Published private(set) var presetName: String
    /// Volumen uniforme: todas las canciones suenan a un nivel parecido.
    @Published var normalize: Bool { didSet { changed() } }
    /// Mono: lo mismo por los dos lados (un solo auricular, altavoz de un lado del coche).
    @Published var mono: Bool { didSet { changed() } }
    /// Balance izquierda (−1) / derecha (+1).
    @Published var balance: Float { didSet { changed() } }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: "eq.enabled") as? Bool ?? false
        let saved = (defaults.array(forKey: "eq.gains") as? [Double])?.map { Float($0) } ?? []
        gains = saved.count == 10 ? saved : Array(repeating: 0, count: 10)
        preamp = (defaults.object(forKey: "eq.preamp") as? Double).map { Float($0) } ?? 0
        presetName = defaults.string(forKey: "eq.preset") ?? "Plano"
        normalize = defaults.object(forKey: "eq.normalize") as? Bool ?? false
        mono = defaults.bool(forKey: "eq.mono")
        balance = (defaults.object(forKey: "eq.balance") as? Double).map { Float($0) } ?? 0
        push()
    }

    var isFlat: Bool { gains.allSatisfy { abs($0) < 0.05 } && abs(preamp) < 0.05 }

    func apply(_ preset: EQPreset) {
        gains = preset.gains.count == 10 ? preset.gains : Array(repeating: 0, count: 10)
        preamp = preset.preamp
        presetName = preset.name
        if !enabled { enabled = true } else { changed() }
    }

    func setGain(_ value: Float, band: Int) {
        guard gains.indices.contains(band) else { return }
        let snapped = (min(max(value, -Self.maxGain), Self.maxGain) * 2).rounded() / 2
        guard snapped != gains[band] else { return }
        gains[band] = snapped
        presetName = "Personalizado"
        changed()
    }

    func setPreamp(_ value: Float) {
        preamp = (min(max(value, -12), 6) * 2).rounded() / 2
        changed()
    }

    func reset() { apply(Self.presets[0]) }

    private func changed() {
        push()
        defaults.set(enabled, forKey: "eq.enabled")
        defaults.set(gains.map { Double($0) }, forKey: "eq.gains")
        defaults.set(Double(preamp), forKey: "eq.preamp")
        defaults.set(presetName, forKey: "eq.preset")
        defaults.set(normalize, forKey: "eq.normalize")
        defaults.set(mono, forKey: "eq.mono")
        defaults.set(Double(balance), forKey: "eq.balance")
    }

    /// Pasa los ajustes al hilo de audio (sin bloquearlo).
    private func push() {
        DSPParams.shared.set(enabled: enabled, gains: gains, preamp: preamp, balance: min(max(balance, -1), 1),
                             mono: mono, limiter: true, normalize: normalize)
    }
}
