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

/// Carátula descargada de internet.
struct RemoteArtwork: View {
    let url: URL?
    var cornerRadius: CGFloat = 4
    var placeholder: String = "music.note"

    var body: some View {
        Rectangle()
            .fill(Theme.elevated)
            .overlay {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: placeholder)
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

/// Carátula de cualquier elemento (iPhone, YouTube, SoundCloud, radio, enlace).
struct ItemArtwork: View {
    let item: MediaItem
    var cornerRadius: CGFloat = 4
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        if item.kind == .local, let track = library.cachedTrack(id: item.ref) {
            TrackThumb(track: track, cornerRadius: cornerRadius)
        } else if let url = item.artworkURL {
            RemoteArtwork(url: url, cornerRadius: cornerRadius, placeholder: item.kind.icon)
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(LinearGradient(colors: [item.kind.color.opacity(0.85), item.kind.color.opacity(0.35)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay {
                    GeometryReader { geo in
                        Image(systemName: item.kind == .local ? "music.note" : item.kind.icon)
                            .font(.system(size: min(geo.size.width, geo.size.height) * 0.38, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
        }
    }
}

/// Portada de playlist: mosaico con las 4 primeras carátulas.
struct PlaylistCover: View {
    let playlist: Playlist
    var cornerRadius: CGFloat = 4

    var body: some View {
        let arts = distinctArtworks
        Group {
            if arts.count >= 4 {
                GeometryReader { geo in
                    let half = geo.size.width / 2
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            ItemArtwork(item: arts[0], cornerRadius: 0).frame(width: half, height: half)
                            ItemArtwork(item: arts[1], cornerRadius: 0).frame(width: half, height: half)
                        }
                        HStack(spacing: 0) {
                            ItemArtwork(item: arts[2], cornerRadius: 0).frame(width: half, height: half)
                            ItemArtwork(item: arts[3], cornerRadius: 0).frame(width: half, height: half)
                        }
                    }
                }
            } else if let first = arts.first {
                ItemArtwork(item: first, cornerRadius: 0)
            } else {
                GradientTile(gradient: Theme.playlistGradient, symbol: "music.note.list", cornerRadius: 0)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var distinctArtworks: [MediaItem] {
        var seen = Set<String>()
        var result: [MediaItem] = []
        for item in playlist.items {
            let key = item.artwork.isEmpty ? item.id : item.artwork
            if seen.insert(key).inserted { result.append(item) }
            if result.count == 4 { break }
        }
        return result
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

// MARK: - Filas

/// Fila de canción/emisora de cualquier fuente, con menú (··· o mantener pulsado).
struct ItemRow: View {
    let item: MediaItem
    var number: Int? = nil
    var playlistID: UUID? = nil
    var showsMenu = true
    let onTap: () -> Void

    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: UserLibrary
    @EnvironmentObject private var router: AudioRouter

    var body: some View {
        let isCurrent = router.active == .player && player.current?.id == item.id
        HStack(spacing: 4) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    if let number {
                        Text("\(number)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(isCurrent ? Theme.accent : Theme.secondaryText)
                            .frame(width: 26)
                    } else {
                        ItemArtwork(item: item, cornerRadius: item.isLive ? 25 : 4)
                            .frame(width: 50, height: 50)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(isCurrent ? Theme.accent : Color.white)
                            .lineLimit(1)
                        HStack(spacing: 4) {
                            if library.isLiked(item) {
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(Theme.accent)
                            }
                            Image(systemName: item.kind.icon)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(item.kind.color)
                            Text(number == nil ? item.subtitle : item.artist)
                        }
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if isCurrent {
                        EqualizerBars(animating: player.isPlaying)
                    } else if item.isLive {
                        Text("EN DIRECTO")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(item.kind.color)
                    } else if item.duration > 0 {
                        Text(Theme.time(item.duration))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showsMenu {
                ItemMenu(item: item, playlistID: playlistID)
            }
        }
        .opacity(library.isHidden(item) ? 0.45 : 1)
        .contextMenu {
            ItemMenuItems(item: item, playlistID: playlistID)
        }
    }
}

struct ItemMenu: View {
    let item: MediaItem
    var playlistID: UUID? = nil

    var body: some View {
        Menu {
            ItemMenuItems(item: item, playlistID: playlistID)
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 34, height: 44)
                .contentShape(Rectangle())
        }
    }
}

/// Acciones de una canción (se usan en el menú ···, al mantener pulsado y en "Ahora suena").
struct ItemMenuItems: View {
    let item: MediaItem
    var playlistID: UUID? = nil
    var includeQueueActions = true

    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: UserLibrary

    var body: some View {
        let liked = library.isLiked(item)
        let hidden = library.isHidden(item)

        Button {
            library.toggleLike(item)
            AppState.shared.toast(liked ? "Quitada de Me gusta" : "Añadida a Me gusta")
        } label: {
            Label(liked ? "Quitar de Me gusta" : "Me gusta", systemImage: liked ? "heart.slash" : "heart")
        }

        Menu {
            Button { Prompt.newPlaylist(with: [item]) } label: {
                Label("Nueva playlist…", systemImage: "plus")
            }
            ForEach(library.playlists) { list in
                Button {
                    let added = library.add([item], to: list.id)
                    AppState.shared.toast(added > 0 ? "Añadida a «\(list.name)»" : "Ya estaba en «\(list.name)»")
                } label: {
                    Label(list.name, systemImage: library.contains(item, in: list.id) ? "checkmark" : "music.note.list")
                }
            }
        } label: {
            Label("Añadir a playlist", systemImage: "text.badge.plus")
        }

        if includeQueueActions {
            Button { player.playNext(item) } label: {
                Label("Reproducir a continuación", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button { player.addToQueue(item) } label: {
                Label("Añadir a la cola", systemImage: "text.line.last.and.arrowtriangle.forward")
            }
        }

        if !item.isLive {
            Button { player.startRadio(from: item) } label: {
                Label("Radio de esta canción", systemImage: "dot.radiowaves.left.and.right")
            }
        }

        if !item.artist.isEmpty && !item.isLive {
            Button { AppState.shared.search(item.artist) } label: {
                Label("Buscar más de \(item.artist)", systemImage: "magnifyingglass")
            }
        }

        if let url = item.shareURL {
            Button { Prompt.share(url) } label: {
                Label("Compartir", systemImage: "square.and.arrow.up")
            }
        }

        if let id = playlistID {
            Button(role: .destructive) { library.remove(item, from: id) } label: {
                Label("Quitar de esta playlist", systemImage: "minus.circle")
            }
        }

        Button(role: hidden ? nil : .destructive) {
            if hidden {
                library.unhide(item)
                AppState.shared.toast("Volverá a sonar")
            } else {
                library.hide(item)
                AppState.shared.toast("Oculta: no sonará en listas, aleatorio ni radio")
            }
        } label: {
            Label(hidden ? "Mostrar de nuevo" : "Ocultar canción", systemImage: hidden ? "eye" : "eye.slash")
        }

        if item.kind == .local, let track = item.track, track.isImported {
            Button(role: .destructive) {
                Prompt.confirm(title: "¿Eliminar «\(item.title)»?",
                               message: "Se borrará el archivo importado de MultiPlay.",
                               action: "Eliminar") { LibraryStore.shared.delete(track) }
            } label: {
                Label("Eliminar archivo", systemImage: "trash")
            }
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

/// Aviso breve flotante.
struct ToastOverlay: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        if let text = app.toastText {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.black)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
                .padding(.horizontal, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
        }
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
