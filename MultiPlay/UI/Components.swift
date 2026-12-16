import AVKit
import MediaPlayer
import SwiftUI

/// Carátula cuadrada con marcador de posición en degradado.
struct ArtworkView: View {
    let image: UIImage?
    var placeholder: String = "music.note"
    var cornerRadius: CGFloat = 8

    var body: some View {
        Rectangle()
            .fill(Color.clear)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ZStack {
                        Theme.gradient
                        GeometryReader { geo in
                            Image(systemName: placeholder)
                                .font(.system(size: min(geo.size.width, geo.size.height) * 0.38, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// Miniatura de canción con caché.
struct TrackThumb: View {
    let track: Track
    @State private var image: UIImage?

    var body: some View {
        ArtworkView(image: image, placeholder: "music.note", cornerRadius: 8)
            .task(id: track.id) { image = await ArtworkCache.shared.thumbnail(for: track) }
    }
}

/// Fila de canción de la biblioteca.
struct TrackRow: View {
    let track: Track
    let isCurrent: Bool
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 12) {
            TrackThumb(track: track)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(isCurrent ? Theme.cyan : Color.primary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if track.isProtected {
                        Image(systemName: "applelogo").font(.caption2)
                    }
                    Text(track.album.isEmpty ? track.artist : "\(track.artist) · \(track.album)")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            if isCurrent {
                EqualizerBars(animating: isPlaying)
            } else if track.duration > 0 {
                Text(Theme.time(track.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

/// Barras animadas de "sonando ahora".
struct EqualizerBars: View {
    let animating: Bool
    var color: Color = Theme.cyan
    @State private var phase = false

    private let high: [CGFloat] = [14, 6, 11]
    private let low: [CGFloat] = [5, 14, 7]

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                Capsule()
                    .fill(color)
                    .frame(width: 3, height: animating ? (phase ? high[i] : low[i]) : 4)
            }
        }
        .frame(width: 16, height: 14, alignment: .bottom)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) { phase.toggle() }
        }
    }
}

/// Línea fina de progreso.
struct ProgressLine: View {
    let progress: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.08))
                Rectangle().fill(color).frame(width: geo.size.width * min(max(progress, 0), 1))
            }
        }
        .frame(height: 2)
    }
}

/// Botón de AirPlay / Bluetooth.
struct RoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(Theme.cyan)
        view.prioritizesVideoDevices = false
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// Control de volumen del sistema.
struct VolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.tintColor = .white
        return view
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}
