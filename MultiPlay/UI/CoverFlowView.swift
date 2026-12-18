import Combine
import SwiftUI

/// Cover Flow: tus álbumes como carátulas en 3D. Desliza para pasar; toca la del centro para darle
/// la vuelta y ver sus canciones; toca una de los lados para ir a ella.
///
/// Para que vaya fluido: el carrusel lleva su propia posición (la pantalla solo se entera al cambiar
/// de álbum), las carátulas se descomprimen fuera del hilo principal y se cargan las vecinas por
/// adelantado, sin sombras caras ni recargas en cada segundo de la canción.
struct CoverFlowView: View {
    @State var origin: Album.Origin
    @ObservedObject private var library = LocalLibrary.shared
    @ObservedObject private var youtubeLibrary = YouTubeLibrary.shared
    @ObservedObject private var playlists = PlaylistStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var albums: [Album] = []
    @State private var center = 0
    @State private var flipped = false
    @State private var backdrop: UIImage?
    @State private var showPlayer = false
    @State private var playingID: String?
    @State private var playingAlbum: Int?
    private let tick = UISelectionFeedbackGenerator()

    private var centerAlbum: Album? { albums.indices.contains(center) ? albums[center] : nil }

    var body: some View {
        GeometryReader { geo in
            if geo.size.width > geo.size.height {
                landscape(geo)
            } else {
                portrait(geo)
            }
        }
        .background { background }
        .preferredColorScheme(.dark)
        .allowsLandscape()
        .onAppear { reload(jumpToPlaying: true) }
        .onChange(of: origin) { _ in flipped = false; reload(jumpToPlaying: true) }
        .onReceive(library.$imported.dropFirst()) { _ in if origin == .local { reload() } }
        .onReceive(library.$device.dropFirst()) { _ in if origin == .local { reload() } }
        .onReceive(youtubeLibrary.$favorites.dropFirst()) { _ in if origin == .youtube { reload() } }
        .onReceive(playlists.$lists.dropFirst()) { _ in if origin == .youtube { reload() } }
        .onReceive(Self.playingChanges) { _ in updatePlaying() }
        .task(id: centerAlbum?.id) {
            guard let album = centerAlbum else { backdrop = nil; return }
            try? await Task.sleep(nanoseconds: 200_000_000)   // no cargar fondos mientras se desliza deprisa
            guard !Task.isCancelled, let image = await RemoteImages.shared.image(for: album.cover) else { return }
            let small = await Task.detached(priority: .utility) { ImageDecoding.tiny(image) }.value
            if !Task.isCancelled { backdrop = small }
        }
        .playerPresenter(isShown: $showPlayer)
    }

    private func strip(size: CGFloat) -> some View {
        CoverFlowStrip(albums: albums, center: $center, flipped: $flipped, playingAlbum: playingAlbum,
                       playingID: playingID, size: size) { album, start, shuffled in
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            album.play(from: start, shuffled: shuffled)
        }
    }

    /// Con el móvil de costado: las carátulas ocupan todo el ancho (de borde a borde, también bajo
    /// la cámara) y debajo una franja con el álbum y los botones.
    private func landscape(_ geo: GeometryProxy) -> some View {
        let insets = geo.safeAreaInsets
        let side = max(insets.leading, insets.trailing)
        // Las carátulas usan todo el alto; la barra de arriba y los datos del álbum van encima.
        let size = min(geo.size.height * 0.60, geo.size.width * 0.36)
        return ZStack {
            if albums.isEmpty {
                VStack { topBar; Spacer(); empty; Spacer() }
            } else {
                strip(size: size)
                    // Más ancho que la zona segura: llega de borde a borde de la pantalla.
                    .frame(width: geo.size.width + insets.leading + insets.trailing, height: geo.size.height)
                    .offset(y: geo.size.height * 0.035)
                VStack(spacing: 0) {
                    topBar.padding(.top, -6)
                    Spacer()
                    landscapeInfo
                        .padding(.horizontal, 8)
                        .padding(.top, 14)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                            .padding(.horizontal, -side - 20)
                            .padding(.bottom, -30)
                            .allowsHitTesting(false))
                }
            }
        }
        .frame(width: geo.size.width, height: geo.size.height)
    }

    private var landscapeInfo: some View {
        HStack(spacing: 14) {
            if let album = centerAlbum {
                if playingAlbum == center { PlayingBars() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(album.title).font(.headline).lineLimit(1)
                    Text("\(album.artist) · \(details(album))").font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                PillButton(title: "Reproducir", icon: "play.fill", filled: true) { album.play() }
                    .frame(width: 150)
                PillButton(title: "Aleatorio", icon: "shuffle") { album.play(shuffled: true) }
                    .frame(width: 140)
                Button { Theme.tap(); showPlayer = true } label: {
                    Image(systemName: "play.circle.fill").font(.system(size: 30))
                }
                .buttonStyle(Pressable())
                .accessibilityLabel("Abrir lo que suena")
            }
        }
        .padding(.bottom, 6)
        .transaction { $0.animation = nil }
    }

    private func portrait(_ geo: GeometryProxy) -> some View {
        // Carátula grande: casi todo el ancho, dejando sitio para los datos y los botones de abajo.
        let size = max(min(geo.size.width * 0.80, (geo.size.height - 300) / 1.37), 160)
        return VStack(spacing: 0) {
                topBar
                if albums.isEmpty {
                    Spacer()
                    empty
                    Spacer()
                } else {
                    Spacer(minLength: 4)
                    strip(size: size)
                        .frame(height: size * 1.40)
                    info
                    Spacer(minLength: 4)
                    scrubber.padding(.horizontal, 24)
                    CoverFlowNowPlaying(showPlayer: $showPlayer).padding(.top, 10)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
    }

    /// Cambia la canción que suena (no cada segundo: solo al cambiar de canción o de origen).
    private static var playingChanges: AnyPublisher<Void, Never> {
        let local = LocalPlayer.shared, youtube = YouTubePlayer.shared
        return Publishers.MergeMany([
            local.$index.map { _ in () }.eraseToAnyPublisher(),
            local.$queue.map { _ in () }.eraseToAnyPublisher(),
            youtube.$index.map { _ in () }.eraseToAnyPublisher(),
            youtube.$queue.map { _ in () }.eraseToAnyPublisher(),
            Activity.shared.$source.map { _ in () }.eraseToAnyPublisher()
        ])
        .receive(on: RunLoop.main)   // @Published avisa antes del cambio: se lee después
        .eraseToAnyPublisher()
    }

    private func updatePlaying() {
        let id = Activity.shared.source == .local ? LocalPlayer.shared.current?.id : YouTubePlayer.shared.current?.id
        playingID = id
        playingAlbum = id.flatMap { id in albums.firstIndex { $0.contains(id) } }
    }

    // MARK: - Datos

    private func reload(jumpToPlaying: Bool = false) {
        let keep = centerAlbum?.id
        albums = origin == .local ? AlbumIndex.local(library.songs) : AlbumIndex.youtube(AlbumIndex.youtubeSongs)
        updatePlaying()
        var target: Int?
        if jumpToPlaying { target = playingAlbum }
        if target == nil, let keep { target = albums.firstIndex { $0.id == keep } }
        center = min(target ?? center, max(albums.count - 1, 0))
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
                Text("Unlimited").tag(Album.Origin.youtube)
            }
            .pickerStyle(.segmented)
            .onChange(of: origin) { _ in tick.selectionChanged() }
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
                    if playingAlbum == center { PlayingBars() }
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
        .transaction { $0.animation = nil }   // el texto cambia al instante, sin animaciones que frenen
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
            let letter = albums[min(center, albums.count - 1)].artist.first.map { String($0).uppercased() } ?? "#"
            HStack(spacing: 12) {
                Text(letter)
                    .font(.headline.monospaced())
                    .frame(width: 24)
                    .foregroundStyle(Theme.accent)
                Slider(value: Binding(get: { Double(center) },
                                      set: { value in
                                          let next = min(max(Int(value.rounded()), 0), albums.count - 1)
                                          guard next != center else { return }
                                          flipped = false
                                          center = next
                                          tick.selectionChanged()
                                      }),
                       in: 0...Double(albums.count - 1))
                    .tint(Theme.secondary)
                    .accessibilityLabel("Recorrer álbumes")
            }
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
                 : "Marca ♥ canciones de Unlimited o añádelas a tus listas: aquí aparecen agrupadas por su álbum.")
                .font(.subheadline).foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 36)
    }

    private var background: some View {
        ZStack {
            Color.black
            if let backdrop {
                Image(uiImage: backdrop).resizable().interpolation(.medium).scaledToFill()
                    .blur(radius: 26).opacity(0.5)
            }
            LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.5), value: backdrop)
    }
}

// MARK: - El carrusel

/// Las carátulas. Lleva su posición dentro (cambia en cada fotograma del dedo) y solo avisa a la
/// pantalla cuando el álbum del centro es otro.
struct CoverFlowStrip: View {
    let albums: [Album]
    @Binding var center: Int
    @Binding var flipped: Bool
    let playingAlbum: Int?
    let playingID: String?
    let size: CGFloat
    let onPlay: (Album, Int, Bool) -> Void

    @State private var position: CGFloat
    @State private var dragStart: CGFloat?
    private let haptic = UISelectionFeedbackGenerator()

    init(albums: [Album], center: Binding<Int>, flipped: Binding<Bool>, playingAlbum: Int?, playingID: String?,
         size: CGFloat, onPlay: @escaping (Album, Int, Bool) -> Void) {
        self.albums = albums
        _center = center
        _flipped = flipped
        self.playingAlbum = playingAlbum
        self.playingID = playingID
        self.size = size
        self.onPlay = onPlay
        _position = State(initialValue: CGFloat(center.wrappedValue))
    }

    private var step: CGFloat { size * 0.30 }   // puntos de arrastre por álbum

    var body: some View {
        let shown = min(max(Int(position.rounded()), 0), albums.count - 1)
        let lo = max(shown - 5, 0)
        let hi = max(min(shown + 5, albums.count - 1), lo)
        ZStack {
            ForEach(lo...hi, id: \.self) { i in card(i) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(drag, including: flipped ? .subviews : .all)   // con la carátula girada, se desplaza su lista
        .onAppear { haptic.prepare() }
        .onChange(of: center) { target in
            // Saltos desde fuera (barra, recarga): se anima hasta allí.
            guard dragStart == nil, Int(position.rounded()) != target else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) { position = CGFloat(target) }
        }
        .task(id: center) { await prefetch(around: center) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(albums.indices.contains(center) ? "\(albums[center].title), \(albums[center].artist)" : "Sin álbumes")
        .accessibilityHint("Desliza arriba o abajo para cambiar de álbum. Toca dos veces para ver sus canciones.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAdjustableAction { direction in go(to: center + (direction == .increment ? 1 : -1)) }
        .accessibilityAction { flip() }
    }

    private func card(_ i: Int) -> some View {
        let d = CGFloat(i) - position
        let distance = abs(d)
        let side = min(distance, 1)
        let sign: CGFloat = d < 0 ? -1 : 1
        // Las de los lados se apilan inclinadas hacia el centro, como en el Cover Flow clásico.
        let x = sign * (side * size * 0.64 + max(distance - 1, 0) * size * 0.22)
        let angle = -Double(max(min(d, 1), -1)) * 64
        let isCenter = i == center
        let isFlipped = isCenter && flipped
        return CoverFlowCard(album: albums[i], size: size, isPlaying: i == playingAlbum,
                             playingID: isCenter ? playingID : nil, isCenter: isCenter, flipped: isFlipped,
                             onPlay: { start, shuffled in onPlay(albums[i], start, shuffled) })
            .equatable()
            .brightness(-Double(side) * 0.22)
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), anchor: .center, perspective: 0.6)
            .scaleEffect(isFlipped ? 1.16 : 1 - side * 0.12)
            .offset(x: x, y: isFlipped ? size * 0.1 : 0)
            .zIndex(isFlipped ? 1000 : -Double(distance))
            .onTapGesture { if isCenter { flip() } else { go(to: i) } }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { value in
                if dragStart == nil {
                    dragStart = position
                    if flipped { withAnimation(.easeOut(duration: 0.2)) { flipped = false } }
                }
                let raw = (dragStart ?? position) - value.translation.width / step
                let last = CGFloat(albums.count - 1)
                // Al pasar del primero o del último, resiste como una goma.
                position = raw < 0 ? raw * 0.3 : (raw > last ? last + (raw - last) * 0.3 : raw)
                let index = min(max(Int(position.rounded()), 0), albums.count - 1)
                if index != center {
                    center = index
                    haptic.selectionChanged()
                    haptic.prepare()
                }
            }
            .onEnded { value in
                let start = dragStart ?? position
                dragStart = nil
                let projected = start - value.predictedEndTranslation.width / step
                go(to: Int(min(max(projected, position - 12), position + 12).rounded()))
            }
    }

    private func go(to index: Int) {
        guard !albums.isEmpty else { return }
        let target = min(max(index, 0), albums.count - 1)
        if target != center {
            flipped = false
            haptic.selectionChanged()
        }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { position = CGFloat(target) }
        center = target
    }

    private func flip() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) { flipped.toggle() }
    }

    /// Carga por adelantado las carátulas vecinas (las más cercanas primero).
    private func prefetch(around index: Int) async {
        try? await Task.sleep(nanoseconds: 120_000_000)
        for offset in 1...8 {
            for i in [index + offset, index - offset] where albums.indices.contains(i) {
                if Task.isCancelled { return }
                let cover = albums[i].cover
                if RemoteImages.shared.cachedImage(for: cover) == nil {
                    _ = await RemoteImages.shared.image(for: cover)
                }
            }
        }
    }
}

/// Una carátula con su reflejo; la del centro tiene por detrás la lista de canciones.
/// Solo se vuelve a dibujar si cambia algo suyo (no en cada fotograma del deslizamiento).
struct CoverFlowCard: View, Equatable {
    let album: Album
    let size: CGFloat
    let isPlaying: Bool
    let playingID: String?
    let isCenter: Bool
    let flipped: Bool
    let onPlay: (_ start: Int, _ shuffled: Bool) -> Void
    @State private var image: UIImage?

    init(album: Album, size: CGFloat, isPlaying: Bool, playingID: String?, isCenter: Bool, flipped: Bool,
         onPlay: @escaping (_ start: Int, _ shuffled: Bool) -> Void) {
        self.album = album
        self.size = size
        self.isPlaying = isPlaying
        self.playingID = playingID
        self.isCenter = isCenter
        self.flipped = flipped
        self.onPlay = onPlay
        _image = State(initialValue: RemoteImages.shared.cachedImage(for: album.cover))
    }

    static func == (a: CoverFlowCard, b: CoverFlowCard) -> Bool {
        a.album.id == b.album.id && a.album.count == b.album.count && a.size == b.size && a.isPlaying == b.isPlaying
            && a.playingID == b.playingID && a.isCenter == b.isCenter && a.flipped == b.flipped
    }

    var body: some View {
        VStack(spacing: 3) {
            Color.clear
                .frame(width: size, height: size)
                .modifier(FlipEffect(angle: flipped ? 180 : 0,
                                     back: isCenter ? AnyView(AlbumBack(album: album, size: size, playingID: playingID, onPlay: onPlay))
                                                    : AnyView(EmptyView())) { front })
            // Reflejo en el «suelo».
            face
                .scaleEffect(x: 1, y: -1)
                .frame(width: size, height: size * 0.36, alignment: .top)
                .clipped()
                .mask(LinearGradient(colors: [.white.opacity(0.3), .clear], startPoint: .top, endPoint: .bottom))
                .opacity(flipped ? 0 : 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .task(id: album.id) {
            if image == nil { image = await RemoteImages.shared.image(for: album.cover) }
        }
    }

    private var face: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [Theme.violet.opacity(0.5), Theme.cyan.opacity(0.3)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.34, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .frame(width: size, height: size)
        .clipped()
    }

    private var front: some View {
        face
            .overlay(Rectangle().stroke(Color.white.opacity(0.08), lineWidth: 1))
            .overlay(alignment: .bottomTrailing) {
                if isPlaying {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.caption.weight(.bold))
                        .padding(6)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(6)
                }
            }
    }
}

/// La cara de atrás: las canciones del álbum.
struct AlbumBack: View {
    let album: Album
    let size: CGFloat
    let playingID: String?
    let onPlay: (_ start: Int, _ shuffled: Bool) -> Void

    var body: some View {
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
                LazyVStack(spacing: 0) {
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
    }
}

/// Barras de «sonando» que siguen el estado del reproductor (sin redibujar toda la pantalla).
struct PlayingBars: View {
    @ObservedObject private var activity = Activity.shared
    @ObservedObject private var local = LocalPlayer.shared
    @ObservedObject private var youtube = YouTubePlayer.shared

    var body: some View {
        Equalizer(playing: activity.source == .local ? local.isPlaying : youtube.isPlaying)
    }
}

/// Lo que suena, para abrir el reproductor sin salir del Cover Flow.
struct CoverFlowNowPlaying: View {
    @Binding var showPlayer: Bool
    @ObservedObject private var activity = Activity.shared
    @ObservedObject private var local = LocalPlayer.shared
    @ObservedObject private var youtube = YouTubePlayer.shared

    var body: some View {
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
            .onTapGesture { Theme.tap(); showPlayer = true }
        } else {
            Color.clear.frame(height: 12)
        }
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
