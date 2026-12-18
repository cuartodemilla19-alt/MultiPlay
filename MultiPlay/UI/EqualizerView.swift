import SwiftUI

/// Ajustes de sonido: ecualizador de 10 bandas con estilos y preamplificador.
struct EqualizerView: View {
    /// Abierto desde una canción de YouTube (el ecualizador solo cambia tu música guardada).
    var forYouTube = false
    @ObservedObject private var sound = SoundSettings.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                if forYouTube {
                    Label("Se aplica a tu música guardada. Unlimited suena con su propio reproductor.", systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
                Toggle(isOn: $sound.enabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ecualizador").font(.headline)
                        Text(sound.enabled ? sound.presetName : "Apagado")
                            .font(.caption).foregroundStyle(Theme.secondary)
                    }
                }
                .tint(Theme.violet)

                presets
                bands
                    .opacity(sound.enabled ? 1 : 0.45)
                preamp
                    .opacity(sound.enabled ? 1 : 0.45)
                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Sonido")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Restablecer") { Theme.tap(); sound.reset() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var presets: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SoundSettings.presets) { preset in
                    let selected = sound.enabled && sound.presetName == preset.name
                    Button {
                        Theme.tap()
                        sound.apply(preset)
                    } label: {
                        Text(preset.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selected ? Color.black : Color.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background {
                                if selected {
                                    Capsule().fill(Theme.accent)
                                } else {
                                    Capsule().fill(Theme.surfaceStrong)
                                }
                            }
                    }
                    .buttonStyle(Pressable())
                }
            }
        }
    }

    private var bands: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(0..<10, id: \.self) { band in
                    Text(Self.db(sound.gains[band]))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            ZStack {
                Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                curve
                HStack(spacing: 0) {
                    ForEach(0..<10, id: \.self) { band in
                        BandSlider(gain: sound.gains[band], label: SoundSettings.bandLabels[band]) { value in
                            if !sound.enabled { sound.enabled = true }
                            sound.setGain(value, band: band)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 220)
            HStack(spacing: 0) {
                ForEach(0..<10, id: \.self) { band in
                    Text(SoundSettings.bandLabels[band])
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.tertiary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 18).fill(Theme.surface))
    }

    /// Línea que une las 10 bandas.
    private var curve: some View {
        GeometryReader { geo in
            Path { path in
                let step = geo.size.width / 10
                for band in 0..<10 {
                    let point = CGPoint(x: step * (CGFloat(band) + 0.5),
                                        y: BandSlider.y(for: sound.gains[band], height: geo.size.height))
                    if band == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .opacity(0.55)
        }
        .allowsHitTesting(false)
    }

    private var preamp: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Preamplificador").font(.subheadline)
                Spacer()
                Text(Self.db(sound.preamp) + " dB")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.secondary)
            }
            Slider(value: Binding(get: { Double(sound.preamp) },
                                  set: { sound.setPreamp(Float($0)) }),
                   in: -12...6)
                .tint(Theme.violet)
        }
    }

    static func db(_ value: Float) -> String {
        if abs(value) < 0.05 { return "0" }
        let text = String(format: "%+.1f", value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }
}

/// Barra vertical de una banda (−12 a +12 dB).
struct BandSlider: View {
    let gain: Float
    let label: String
    let onChange: (Float) -> Void

    private static let inset: CGFloat = 11

    static func y(for gain: Float, height: CGFloat) -> CGFloat {
        let usable = max(height - inset * 2, 1)
        return inset + usable * CGFloat(0.5 - Double(gain) / Double(SoundSettings.maxGain) / 2)
    }

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            ZStack {
                Capsule()
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 4, height: max(height - Self.inset * 2, 1))
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 20, height: 20)
                    .shadow(color: Theme.violet.opacity(0.6), radius: 6)
                    .position(x: geo.size.width / 2, y: Self.y(for: gain, height: height))
            }
            .frame(width: geo.size.width, height: height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let usable = max(height - Self.inset * 2, 1)
                        let ratio = Double((drag.location.y - Self.inset) / usable)
                        onChange(Float((0.5 - ratio) * 2) * SoundSettings.maxGain)
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("\(label) hercios")
        .accessibilityValue("\(EqualizerView.db(gain)) decibelios")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onChange(gain + 1)
            case .decrement: onChange(gain - 1)
            @unknown default: break
            }
        }
    }
}
