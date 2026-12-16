import AVKit
import MediaPlayer
import SwiftUI

// MARK: - Carátulas

/// Carátula con marcador de posición en degradado.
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

/// Carátula descargada de internet (YouTube).
struct RemoteArtwork: View {
    let url: URL?
    var cornerRadius: CGFloat = 4

    var body: some View {
        Rectangle()
            .fill(Theme.elevated)
            .overlay {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "music.note")
                            .font(.title3)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// Miniatura de canción local con caché.
struct TrackThumb: View {
    let track: Track
    var cornerRadius: CGFloat = 4
    @State private var image: UIImage?

    var body: some View {
        ArtworkView(image: image, placeholder: "music.note", cornerRadius: cornerRadius)
            .task(id: track.id) { image = await ArtworkCache.shared.thumbnail(for: track) }
    }
}

/// Cuadro de color con un símbolo (listas como "Me gusta").
struct GradientTile: View {
    let gradient: LinearGradient
    let symbol: String
    var cornerRadius: CGFloat = 4

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(gradient)
            .overlay {
                GeometryReader { geo in
                    Image(systemName: symbol)
                        .font(.system(size: min(geo.size.width, geo.size.height) * 0.38, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
    }
}

// MARK: - Filas de canciones

/// Fila de canción local.
struct TrackRow: View {
    let track: Track
    let isCurrent: Bool
    let isPlaying: Bool
    var number: Int? = nil
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                if let number {
                    Text("\(number)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(isCurrent ? Theme.accent : Theme.secondaryText)
                        .frame(width: 26)
                } else {
                    TrackThumb(track: track).frame(width: 50, height: 50)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(isCurrent ? Theme.accent : Color.white)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        if track.isProtected {
                            Image(systemName: "applelogo").font(.caption2)
                        }
                        Text(number == nil && !track.album.isEmpty ? "\(track.artist) · \(track.album)" : track.artist)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                }
                Spacer(minLength: 8)
                if isCurrent {
                    EqualizerBars(animating: isPlaying)
                } else if track.duration > 0 {
                    Text(Theme.time(track.duration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Fila de canción de YouTube con menú (Me gusta, a continuación).
struct SongRow: View {
    let song: YouTubeSong
    let isCurrent: Bool
    let isPlaying: Bool
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    RemoteArtwork(url: song.thumbnailURL, cornerRadius: 4)
                        .frame(width: 50, height: 50)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(song.title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(isCurrent ? Theme.accent : Color.white)
                            .lineLimit(1)
                        HStack(spacing: 4) {
                            Image(systemName: "play.rectangle.fill")
                                .font(.caption2)
                                .foregroundStyle(Theme.color(for: .youtube))
                            Text(song.subtitle.isEmpty ? "YouTube" : song.subtitle)
                        }
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if isCurrent {
                        EqualizerBars(animating: isPlaying)
                    } else if song.duration > 0 {
                        Text(Theme.time(song.duration))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            SongMenu(song: song)
        }
    }
}

struct SongMenu: View {
    let song: YouTubeSong
    @EnvironmentObject private var youtube: YouTubeController

    var body: some View {
        Menu {
            let liked = youtube.isLiked(song)
            Button { youtube.toggleLike(song) } label: {
                Label(liked ? "Quitar de Me gusta" : "Añadir a Me gusta", systemImage: liked ? "heart.slash" : "heart")
            }
            Button { youtube.playNext(song) } label: {
                Label("Reproducir a continuación", systemImage: "text.badge.plus")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 34, height: 44)
                .contentShape(Rectangle())
        }
    }
}

// MARK: - Piezas de diseño

/// Título de sección grande.
struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.title2.bold())
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
    }
}

/// Tarjeta cuadrada para carruseles horizontales.
struct MediaCard<Art: View>: View {
    let title: String
    let subtitle: String
    var width: CGFloat = 148
    var circle = false
    @ViewBuilder let art: () -> Art

    var body: some View {
        VStack(alignment: circle ? .center : .leading, spacing: 8) {
            art()
                .frame(width: width, height: width)
                .clipShape(RoundedRectangle(cornerRadius: circle ? width / 2 : 6, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
            VStack(alignment: circle ? .center : .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(width: width)
    }
}

/// Tarjeta de color de un género musical.
struct GenreCard: View {
    let genre: Theme.Genre

    var body: some View {
        ZStack(alignment: .topLeading) {
            genre.color
            Image(systemName: genre.symbol)
                .font(.system(size: 50, weight: .bold))
                .foregroundStyle(.white.opacity(0.88))
                .rotationEffect(.degrees(20))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .offset(x: 8, y: 6)
            Text(genre.title)
                .font(.headline.bold())
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(12)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// Botón de reproducir grande y redondo.
struct PlayCircleButton: View {
    let isPlaying: Bool
    var size: CGFloat = 54
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Theme.accent)
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundStyle(.black)
                    .offset(x: isPlaying ? 0 : size * 0.04)
            }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
        }
        .buttonStyle(.plain)
    }
}

/// Píldora de filtro.
struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .foregroundStyle(selected ? Color.black : Color.white)
                .background(selected ? Theme.accent : Color.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Barras animadas de "sonando ahora".
struct EqualizerBars: View {
    let animating: Bool
    var color: Color = Theme.accent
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
    var color: Color = .white
    var track: Color = Color.white.opacity(0.2)

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(color).frame(width: geo.size.width * min(max(progress, 0), 1))
            }
        }
        .frame(height: 2)
    }
}

/// Barra de progreso arrastrable de la pantalla "Ahora suena".
struct ScrubBar: View {
    let elapsed: Double
    let duration: Double
    let onSeek: (Double) -> Void
    @State private var dragValue: Double?

    var body: some View {
        let value = dragValue ?? min(elapsed, duration)
        let fraction = duration > 0 ? min(max(value / duration, 0), 1) : 0
        let dragging = dragValue != nil

        VStack(spacing: 4) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.25)).frame(height: 4)
                    Capsule().fill(Color.white).frame(width: width * fraction, height: 4)
                    Circle()
                        .fill(Color.white)
                        .frame(width: dragging ? 16 : 12, height: dragging ? 16 : 12)
                        .offset(x: width * fraction - (dragging ? 8 : 6))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            guard duration > 0 else { return }
                            dragValue = min(max(g.location.x / width, 0), 1) * duration
                        }
                        .onEnded { _ in
                            if let v = dragValue { onSeek(v) }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { dragValue = nil }
                        }
                )
            }
            .frame(height: 22)
            HStack {
                Text(Theme.time(value))
                Spacer()
                Text(duration > 0 ? "-" + Theme.time(max(duration - value, 0)) : "--:--")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(Color.white.opacity(0.65))
        }
        .animation(.easeOut(duration: 0.15), value: dragging)
    }
}

// MARK: - Controles del sistema

/// Botón de AirPlay / Bluetooth.
struct RoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(Theme.accent)
        view.prioritizesVideoDevices = false
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

extension View {
    /// Menú contextual "Eliminar" solo cuando se puede borrar.
    @ViewBuilder
    func deletable(_ enabled: Bool, action: @escaping () -> Void) -> some View {
        if enabled {
            contextMenu {
                Button(role: .destructive, action: action) {
                    Label("Eliminar de MultiPlay", systemImage: "trash")
                }
            }
        } else {
            self
        }
    }
}
