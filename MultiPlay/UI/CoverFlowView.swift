import SwiftUI

/// Cover Flow: tus álbumes como carátulas en 3D. Desliza para pasar; toca la del centro para darle
/// la vuelta y ver sus canciones; toca una de los lados para ir a ella.
struct CoverFlowView: View {
    @State var origin: Album.Origin
    @ObservedObject private var library = LocalLibrary.shared
    @ObservedObject private var youtubeLibrary = YouTubeLibrary.shared
    @ObservedObject private var playlists = PlaylistStore.shared
    @ObservedObject private var activity = Activity.shared
    @ObservedObject private var local = LocalPlayer.shared
    @ObservedObject private var youtube = YouTubePlayer.shared
    @Environment(\.dismiss) private var dismiss

    @State private var albums: [Album] = []
    @State private var position: CGFloat = 0
    @State private var dragStart: CGFloat?
    @State private var flipped = false
    @State private var backdrop: UIImage?
    @State private var showPlayer = false
    @State private var lastTick = 0
    private let tick = UISelectionFeedbackGenerator()

    private var center: Int { albums.isEmpty ? 0 : min(max(Int(position.rounded()), 0), albums.count - 1) }
    private var centerAlbum: Album? { albums.isEmpty ? nil : albums[center] }

    /// El id de la canción que suena (para marcar su álbum).
    private var playingID: String? {
        activity.source == .local ? local.current?.id : youtube.current?.id
    }

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width * 0.58, geo.size.height * 0.40)
            VStack(spacing: 0) {
                topBar
                if albums.isEmpty {
                    Spacer()
                    empty
                    Spacer()
                } else {
                    Spacer(minLength: 8)
                    flow(size: size, width: geo.size.width)
                        .frame(height: size * 1.45)
                    info.padding(.top, 6)
                    Spacer(minLength: 8)
                    scrubber.padding(.horizontal, 24)
                    nowPlaying.padding(.top, 10)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background { background }
        .preferredColorScheme(.dark)
        .onAppear { reload(jumpToPlaying: true) }
        .onChange(of: origin) { _ in flipped = false; reload(jumpToPlaying: true) }
        .onReceive(library.$imported) { _ in if origin == .local { reload() } }
        .onReceive(library.$device) { _ in if origin == .local { reload() } }
        .onReceive(youtubeLibrary.$favorites) { _ in if origin == .youtube { reload() } }
        .onReceive(playlists.$lists) { _ in if origin == .youtube { reload() } }
        .task(id: centerAlbum?.id) {
            guard let album = centerAlbum else { backdrop = nil; return }
            try? await Task.sleep(nanoseconds: 150_000_000)   // no cargar fondos mientras se desliza deprisa
            backdrop = await RemoteImages.shared.image(for: album.cover)
        }
        .sheet(isPresented: $showPlayer) { PlayerScreen().presentationDragIndicator(.visible) }
    }

    // MARK: - Datos

    private func reload(jumpToPlaying: Bool = false) {
        let keep = centerAlbum?.id
        albums = origin == .local ? AlbumIndex.local(library.songs) : AlbumIndex.youtube(AlbumIndex.youtubeSongs)
        var target: Int?
        if jumpToPlaying, let id = playingID {
            target = albums.firstIndex { album in album.tracks.contains { $0.id == id } }
        }
        if target == nil, let keep { target = albums.firstIndex { $0.id == keep } }
        position = CGFloat(min(target ?? Int(position.rounded()), max(albums.count - 1, 0)))
        lastTick = center
    }

    // MARK: - Carátulas

    private func flow(size: CGFloat, width: CGFloat) -> some View {
        let step = size * 0.32   // puntos de arrastre por álbum
        let window = max(Int(width / (size * 0.22)) / 2 + 2, 4)
        let lo = max(center - window, 0)
        let hi = min(center + window, albums.count - 1)
        return ZStack {
            ForEach(lo...hi, id: \.self) { i in
                card(i, size: size)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 6)
            .onChanged { value in
                if dragStart == nil { dragStart = position }
                let raw = (dragStart ?? 0) - value.translation.width / step
                position = min(max(raw, -0.45), CGFloat(albums.count - 1) + 0.45)
                if center != lastTick { lastTick = center; tick.selectionChanged() }
            }
            .onEnded { value in
                let projected = (dragStart ?? position) - value.predictedEndTranslation.width / step
                dragStart = nil
                go(to: Int(projected.rounded()))
            }, including: flipped ? .subviews : .all)   // con la carátula girada, se desplaza su lista
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(centerAlbum.map { "\($0.title), \($0.artist)" } ?? "Sin álbumes")
        .accessibilityHint("Desliza arriba o abajo para cambiar de álbum. Toca dos veces para ver sus canciones.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAdjustableAction { direction in
            go(to: center + (direction == .increment ? 1 : -1))
        }
        .accessibilityAction { flip() }
    }

    private func card(_ i: Int, size: CGFloat) -> some View {
        let album = albums[i]
        let d = CGFloat(i) - position
        let side = min(abs(d), 1)
        let sign: CGFloat = d < 0 ? -1 : 1
        // Las de los lados se apilan inclinadas hacia el centro, como en el Cover Flow clásico.
        let x = sign * (side * size * 0.66 + max(abs(d) - 1, 0) * size * 0.24)
        let angle = -Double(max(min(d, 1), -1)) * 62
        let isFlipped = i == center && flipped
        return AlbumCard(album: album, size: size, flipAngle: isFlipped ? 180 : 0,
                         isPlaying: playingID.map { id in album.tracks.contains { $0.id == id } } ?? false,
                         playingID: playingID,
                         onPlay: { start, shuffled in play(album, from: start, shuffled: shuffled) })
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), anchor: .center, perspective: 0.5)
            .scaleEffect(isFlipped ? 1.18 : 1 - side * 0.14)
            .offset(x: x, y: isFlipped ? size * 0.12 : 0)
            .zIndex(isFlipped ? 1000 : -Double(abs(d)))
            .onTapGesture {
                if i == center { flip() } else { go(to: i) }
            }
    }

    private func go(to index: Int) {
        guard !albums.isEmpty else { return }
        let target = min(max(index, 0), albums.count - 1)
        if target != center { flipped = false }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { position = CGFloat(target) }
        if target != lastTick { lastTick = target; tick.selectionChanged() }
    }

    private func flip() {
        Theme.tap()
        withAnimation(.spring(response: 0.55, dampingFraction: 0.8)) { flipped.toggle() }
    }

    private func play(_ album: Album, from start: Int, shuffled: Bool) {
        Theme.tap()
        album.play(from: start, shuffled: shuffled)
    }

    // MARK: - Partes

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { Theme.tap(); dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 38, height: 38)
                    .background(Theme.surfaceStrong, in: Circle())
            }
            .buttonStyle(Pressable())
            .accessibilityLabel("Cerrar")
            Picker("Origen", selection: $origin) {
                Text("Tu música").tag(Album.Origin.local)
                Text("YouTube").tag(Album.Origin.youtube)
            }
            .pickerStyle(.segmented)
            Text(albums.isEmpty ? "" : "\(center + 1)/\(albums.count)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(Theme.secondary)
                .frame(minWidth: 44, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
    }

    private var info: some View {
        VStack(spacing: 5) {
            if let album = centerAlbum {
                HStack(spacing: 6) {
                    if playingID.map({ id in album.tracks.contains { $0.id == id } }) == true {
                        Equalizer(playing: activity.source == .local ? local.isPlaying : youtube.isPlaying)
                    }
                    Text(album.title).font(.title3.weight(.bold)).lineLimit(1)
                }
                Text(album.artist).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1)
                Text(details(album)).font(.caption).foregroundStyle(Theme.tertiary)
                HStack(spacing: 10) {
                    PillButton(title: "Reproducir", icon: "play.fill", filled: true) { album.play() }
                    PillButton(title: "Aleatorio", icon: "shuffle") { album.play(shuffled: true) }
                }
                .frame(maxWidth: 320)
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, 24)
        .animation(.easeOut(duration: 0.15), value: centerAlbum?.id)
    }

    private func details(_ album: Album) -> String {
        var parts = [songCount(album.count)]
        if album.duration > 0 { parts.append("\(max(Int(album.duration / 60), 1)) min") }
        if album.origin == .youtube { parts.append("guardadas por ti") }
        return parts.joined(separator: " · ")
    }

    /// Para saltar deprisa en bibliotecas grandes: barra con la inicial del artista.
    @ViewBuilder
    private var scrubber: some View {
        if albums.count > 8 {
            let letter = albums[center].artist.first.map { String($0).uppercased() } ?? "#"
            HStack(spacing: 12) {
                Text(letter)
                    .font(.headline.monospaced())
                    .frame(width: 24)
                    .foregroundStyle(Theme.accent)
                Slider(value: Binding(get: { Double(min(max(position, 0), CGFloat(albums.count - 1))) },
                                      set: { value in
                                          flipped = false
                                          position = CGFloat(value.rounded())
                                          if center != lastTick { lastTick = center; tick.selectionChanged() }
                                      }),
                       in: 0...Double(albums.count - 1))
                    .tint(Theme.secondary)
                    .accessibilityLabel("Recorrer álbumes")
            }
        }
    }

    /// Lo que suena, para abrir el reproductor sin salir del Cover Flow.
    @ViewBuilder
    private var nowPlaying: some View {
        let isLocal = activity.source == .local
        let title = isLocal ? local.current?.title : youtube.current?.title
        if let title {
            let playing = isLocal ? local.isPlaying : youtube.isPlaying
            HStack(spacing: 12) {
                CoverArt(source: isLocal ? local.nowArtwork : youtube.nowArtwork, size: 38, radius: 6)
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 6)
                Button { Theme.tap(); if isLocal { local.toggle() } else { youtube.toggle() } } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 20)).frame(width: 40, height: 40)
                }
                .accessibilityLabel(playing ? "Pausa" : "Reproducir")
                Button { Theme.tap(); if isLocal { local.next() } else { youtube.next() } } label: {
                    Image(systemName: "forward.fill").font(.system(size: 17)).frame(width: 36, height: 40)
                }
                .accessibilityLabel("Siguiente")
            }
            .buttonStyle(Pressable())
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
            .contentShape(Rectangle())
            .onTapGesture { showPlayer = true }
        } else {
            Color.clear.frame(height: 12)
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.stack.fill")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(Theme.accent)
            Text("Aún no hay álbumes").font(.headline)
            Text(origin == .local
                 ? "Importa canciones o da acceso a la música del iPhone. Se agrupan por el álbum de sus etiquetas (o por la carpeta en la que estén)."
                 : "Marca ♥ canciones de YouTube o añádelas a tus listas: aquí aparecen agrupadas por su álbum.")
                .font(.subheadline).foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 36)
    }

    private var background: some View {
        ZStack {
            Color.black
            if let backdrop {
                Image(uiImage: backdrop).resizable().scaledToFill()
                    .blur(radius: 70).opacity(0.45)
            }
            LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: backdrop)
    }
}

/// Una carátula con su reflejo. Por detrás, la lista de canciones.
struct AlbumCard: View {
    let album: Album
    let size: CGFloat
    var flipAngle: Double
    var isPlaying: Bool
    var playingID: String?
    var onPlay: (_ start: Int, _ shuffled: Bool) -> Void

    var body: some View {
        VStack(spacing: 3) {
            Color.clear
                .frame(width: size, height: size)
                .modifier(FlipEffect(angle: flipAngle, back: AnyView(back)) {
                    front
                })
            // Reflejo en el «suelo».
            CoverArt(source: album.cover, size: size, radius: 4)
                .scaleEffect(x: 1, y: -1)
                .frame(width: size, height: size * 0.38, alignment: .top)
                .clipped()
                .mask(LinearGradient(colors: [.white.opacity(0.32), .clear], startPoint: .top, endPoint: .bottom))
                .opacity(flipAngle > 0 ? 0 : 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var front: some View {
        CoverArt(source: album.cover, size: size, radius: 4)
            .overlay(alignment: .bottomTrailing) {
                if isPlaying {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.caption.weight(.bold))
                        .padding(6)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(6)
                }
            }
            .shadow(color: .black.opacity(0.6), radius: 14, y: 8)
    }

    private var back: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(album.title).font(.caption.weight(.bold)).lineLimit(1)
                    Text(album.artist).font(.caption2).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button { onPlay(0, true) } label: {
                    Image(systemName: "shuffle").font(.caption.weight(.bold)).frame(width: 26, height: 26)
                }
                .accessibilityLabel("Aleatorio")
                Button { onPlay(0, false) } label: {
                    Image(systemName: "play.fill").font(.caption.weight(.bold)).frame(width: 26, height: 26)
                        .background(Theme.accent, in: Circle()).foregroundStyle(.black)
                }
                .accessibilityLabel("Reproducir álbum")
            }
            .buttonStyle(Pressable())
            Divider().overlay(Color.white.opacity(0.15))
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(Array(album.tracks.enumerated()), id: \.offset) { n, track in
                        let current = track.id == playingID
                        Button { onPlay(n, false) } label: {
                            HStack(spacing: 6) {
                                Text("\(n + 1)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Theme.tertiary)
                                    .frame(width: 18, alignment: .trailing)
                                Text(track.title)
                                    .font(.caption.weight(current ? .bold : .regular))
                                    .foregroundStyle(current ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if track.duration > 0 {
                                    Text(Theme.time(track.duration))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(Theme.tertiary)
                                }
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(10)
        .frame(width: size, height: size)
        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.7), radius: 18, y: 10)
    }
}

/// Gira la carátula en 3D y, al pasar de 90°, enseña la cara de atrás.
struct FlipEffect<Front: View>: ViewModifier, Animatable {
    var angle: Double
    let back: AnyView
    let front: () -> Front

    init(angle: Double, back: AnyView, @ViewBuilder front: @escaping () -> Front) {
        self.angle = angle
        self.back = back
        self.front = front
    }

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        let showingBack = angle > 90
        return ZStack {
            front().opacity(showingBack ? 0 : 1).allowsHitTesting(!showingBack)
            back
                .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                .opacity(showingBack ? 1 : 0)
                .allowsHitTesting(showingBack)
        }
        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
    }
}
