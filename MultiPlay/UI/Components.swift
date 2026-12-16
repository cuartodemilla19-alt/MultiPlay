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

/// Carátula descargada de internet (con caché y reducida al tamaño de pantalla).
struct RemoteArtwork: View {
    let url: URL?
    var cornerRadius: CGFloat
    var placeholder: String
    @State private var image: UIImage?

    private static let maxPixel = 480

    init(url: URL?, cornerRadius: CGFloat = 4, placeholder: String = "music.note") {
        self.url = url
        self.cornerRadius = cornerRadius
        self.placeholder = placeholder
        // Si ya está en memoria se pinta al momento, sin parpadeo al desplazar.
        _image = State(initialValue: url.flatMap { RemoteImageCache.shared.cached($0, maxPixel: Self.maxPixel) })
    }

    var body: some View {
        Rectangle()
            .fill(Theme.elevated)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: placeholder)
                        .font(.title3)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: url) {
                guard let url else { image = nil; return }
                if let hit = RemoteImageCache.shared.cached(url, maxPixel: Self.maxPixel) {
                    if image !== hit { image = hit }
                    return
                }
                let loaded = await RemoteImageCache.shared.image(url, maxPixel: Self.maxPixel)
                if !Task.isCancelled { image = loaded }
            }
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
                // Brillo suave arriba a la izquierda, como un cristal.
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.22), .clear],
                                         startPoint: .topLeading, endPoint: .center))
            }
            .overlay {
                GeometryReader { geo in
                    Image(systemName: symbol)
                        .font(.system(size: min(geo.size.width, geo.size.height) * 0.36, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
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
                        ItemArtwork(item: item, cornerRadius: item.isLive ? 25 : 8)
                            .frame(width: 50, height: 50)
                            .overlay {
                                RoundedRectangle(cornerRadius: item.isLive ? 25 : 8, style: .continuous)
                                    .strokeBorder(isCurrent ? Theme.accent.opacity(0.8) : Theme.hairline,
                                                  lineWidth: isCurrent ? 1 : 0.6)
                            }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.system(size: 16, weight: .medium))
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
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if isCurrent {
                        EqualizerBars(animating: player.isPlaying)
                    } else if item.isLive {
                        Text("LIVE")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .tracking(1.2)
                            .foregroundStyle(item.kind.color)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .overlay(Capsule().strokeBorder(item.kind.color.opacity(0.6), lineWidth: 0.7))
                    } else if item.duration > 0 {
                        Text(Theme.time(item.duration))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("itemRow")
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

/// Título de sección.
struct SectionTitle: View {
    let text: String
    var eyebrow: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let eyebrow { Eyebrow(text: eyebrow) }
            Text(text)
                .font(.system(size: 21, weight: .semibold))
                .tracking(-0.3)
                .foregroundStyle(.white)
                .lineLimit(1)
        }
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
    /// Proporción ancho/alto de la imagen (1 = cuadrada, 16/9 = vídeo).
    var aspect: CGFloat = 1
    @ViewBuilder let art: () -> Art

    var body: some View {
        let radius = circle ? width / 2 : 14
        VStack(alignment: circle ? .center : .leading, spacing: 9) {
            art()
                .frame(width: width, height: circle ? width : width / aspect)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.6))
            VStack(alignment: circle ? .center : .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(width: width)
    }
}

/// Tarjeta de un género: cristal oscuro con un halo del color del género.
struct GenreCard: View {
    let genre: Theme.Genre

    var body: some View {
        ZStack(alignment: .topLeading) {
            Theme.surface
            RadialGradient(colors: [genre.color.opacity(0.85), genre.color.opacity(0.15), .clear],
                           center: .bottomTrailing, startRadius: 4, endRadius: 170)
            Image(systemName: genre.symbol)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.white.opacity(0.92))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(12)
            Text(genre.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(12)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.6))
        .contentShape(Rectangle())
    }
}

/// Botón de reproducir: círculo con el degradado de la app y un brillo suave.
struct PlayCircleButton: View {
    let isPlaying: Bool
    var size: CGFloat = 54
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Theme.gradient)
                Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8)
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.85))
                    .offset(x: isPlaying ? 0 : size * 0.04)
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
    }
}

/// Píldora de filtro: contorno de neón cuando está elegida.
struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 15)
                .padding(.vertical, 7)
                .foregroundStyle(selected ? Theme.accent : Color.white.opacity(0.85))
                .background(selected ? Theme.accent.opacity(0.14) : Color.white.opacity(0.05), in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Theme.accent.opacity(0.85) : Theme.hairline,
                                                lineWidth: selected ? 1 : 0.6))
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.2), value: selected)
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

/// Línea fina de progreso (con el degradado de la app si no se indica color).
struct ProgressLine: View {
    let progress: Double
    var color: Color? = nil
    var track: Color = Color.white.opacity(0.14)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width * min(max(progress, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                if let color {
                    Capsule().fill(color).frame(width: w)
                } else {
                    Capsule().fill(Theme.accentGradient).frame(width: w)
                }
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
                    Capsule().fill(Color.white.opacity(0.14)).frame(height: 3)
                    Capsule().fill(Theme.accentGradient).frame(width: width * fraction, height: 3)
                    Circle()
                        .fill(Color.white)
                        .frame(width: dragging ? 16 : 11, height: dragging ? 16 : 11)
                        .shadow(color: Theme.accent.opacity(0.9), radius: dragging ? 10 : 6)
                        .offset(x: width * fraction - (dragging ? 8 : 5.5))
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
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Color.white.opacity(0.55))
        }
        .animation(.easeOut(duration: 0.15), value: dragging)
    }
}

/// Aviso breve flotante.
struct ToastOverlay: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        if let text = app.toastText {
            HStack(spacing: 10) {
                Circle().fill(Theme.accentGradient).frame(width: 6, height: 6)
                    .shadow(color: Theme.accent, radius: 4)
                Text(text)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
            }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .glass(cornerRadius: 14)
                .environment(\.colorScheme, .dark)
                .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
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

// MARK: - Distintivo de versión

/// Sello pequeño "✦ 2.6": indica de un vistazo que está instalada la versión mejorada.
struct VersionBadge: View {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkle")
                .font(.system(size: 9, weight: .bold))
            Text(Self.version)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(Theme.accentGradient)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Theme.accent.opacity(0.08), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.accentGradient, lineWidth: 0.8))
        .shadow(color: Theme.accent.opacity(0.35), radius: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Versión mejorada \(Self.version)")
        .accessibilityIdentifier("versionBadge")
    }
}
