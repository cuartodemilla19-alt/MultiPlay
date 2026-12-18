import SwiftUI
import UIKit

enum Theme {
    static let background = Color.black
    static let surface = Color.white.opacity(0.06)
    static let surfaceStrong = Color.white.opacity(0.10)
    static let secondary = Color.white.opacity(0.55)
    static let tertiary = Color.white.opacity(0.32)
    static let violet = Color(red: 0.58, green: 0.47, blue: 1.0)
    static let cyan = Color(red: 0.30, green: 0.82, blue: 1.0)
    static let accent = LinearGradient(colors: [violet, cyan], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let s = Int(seconds.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
}

/// Carátula de una canción, o un degradado con una nota si no tiene.
struct Artwork: View {
    let song: Song?
    var size: CGFloat
    var radius: CGFloat = 8
    @State private var image: UIImage?

    init(song: Song?, size: CGFloat, radius: CGFloat = 8) {
        self.song = song
        self.size = size
        self.radius = radius
        _image = State(initialValue: ArtworkLoader.shared.cached(song))
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Theme.accent.opacity(0.35)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.38, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .task(id: song?.id) {
            if let hit = ArtworkLoader.shared.cached(song) { image = hit; return }
            image = nil
            image = await ArtworkLoader.shared.image(for: song)
        }
    }
}

/// Campo de búsqueda redondeado.
struct SearchField: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary)
            TextField(placeholder, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.tertiary)
                }
                .accessibilityLabel("Borrar")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Botón en forma de píldora.
struct PillButton: View {
    let title: String
    let icon: String
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: { Theme.tap(); action() }) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .foregroundStyle(filled ? Color.black : Color.white)
                .background {
                    if filled { Capsule().fill(Theme.accent) } else { Capsule().fill(Theme.surfaceStrong) }
                }
        }
        .buttonStyle(Pressable())
    }
}

/// Se encoge un poco al tocar.
struct Pressable: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Indicador animado de «sonando».
struct Equalizer: View {
    var playing: Bool
    @State private var phase = false
    private let low: [CGFloat] = [5, 12, 7]
    private let high: [CGFloat] = [12, 6, 10]

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 3, height: playing ? (phase ? high[i] : low[i]) : 4)
            }
        }
        .frame(width: 14, height: 12, alignment: .bottom)
        .onAppear { withAnimation(.easeInOut(duration: 0.45).repeatForever()) { phase.toggle() } }
    }
}
