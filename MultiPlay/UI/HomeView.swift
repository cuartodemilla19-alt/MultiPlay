import SwiftUI

/// Pestaña Inicio: saludo, continuar escuchando, accesos rápidos, tu mezcla,
/// lo escuchado en YouTube, playlists, resumen, radios y géneros.
struct HomeView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var user: UserLibrary
    private var player: Player { .shared }
    @State private var showSettings = false
    @State private var radios: [MediaItem] = []
    @State private var mix: [MediaItem] = []
    @State private var mixSeedID: String?

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    private var sortedPlaylists: [Playlist] {
        user.playlists.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            return a.updated > b.updated
        }
    }

    /// Lo escuchado en YouTube (navegador o reproductor): primero lo más reciente,
    /// después lo más escuchado que no esté ya en la lista.
    private var youtubeItems: [MediaItem] { user.youtubeHistory(limit: 20) }

    /// Semilla de "Tu mezcla": lo más escuchado, o lo último si aún no hay estadísticas.
    private var mixSeed: MediaItem? {
        user.topItems.first(where: { !$0.item.isLive })?.item ?? user.recent.first(where: { !$0.isLive })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    header
                    if let last = user.recent.first { ResumeCard(item: last) }
                    shortcuts
                    if !mix.isEmpty { mixSection }
                    if !youtubeItems.isEmpty { youtubeSection }
                    playlistsSection
                    if user.recent.count > 1 { recentSection }
                    statsCard
                    if !radios.isEmpty { radioSection }
                    genresSection
                    if !library.albums.isEmpty { albumsSection }
                    if !library.artists.isEmpty { artistsSection }
                }
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
            .auroraBackground()
            .toolbar(.hidden, for: .navigationBar)
            .withMiniPlayer()
            .navigationDestination(for: LibraryRoute.self) { RouteView(route: $0) }
            .sheet(isPresented: $showSettings) { SettingsView().appEnvironment() }
            .task {
                if radios.isEmpty { radios = (try? await RadioBrowser.popular()) ?? [] }
            }
            .task(id: mixSeed?.id) { await loadMix() }
        }
    }

    private func loadMix() async {
        guard let seed = mixSeed, seed.id != mixSeedID || mix.isEmpty else { return }
        let items = await RadioMix.related(to: seed)
        let fresh = items.filter { $0.id != seed.id && !user.isHidden($0) }
        guard !fresh.isEmpty else { return }
        mixSeedID = seed.id
        mix = Array(fresh.prefix(25))
    }

    // MARK: - Cabecera

    private var header: some View {
        HStack(alignment: .bottom, spacing: 10) {
            ScreenTitle(eyebrow: Date().formatted(.dateTime.weekday(.wide).day().month(.wide)),
                        title: Theme.greeting())
            Spacer()
            VersionBadge()
                .padding(.bottom, 11)
            NavigationLink(value: LibraryRoute.stats) { roundIcon("chart.xyaxis.line") }
            Button { showSettings = true } label: { roundIcon("slider.horizontal.3") }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private func roundIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .background(Theme.surface, in: Circle())
            .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 0.6))
    }

    // MARK: - Accesos rápidos (cuadrícula 2 columnas)

    private var shortcuts: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            NavigationLink(value: LibraryRoute.liked) {
                shortcut("Me gusta") { GradientTile(gradient: Theme.likedGradient, symbol: "heart.fill", cornerRadius: 10) }
            }
            NavigationLink(value: LibraryRoute.allSongs) {
                shortcut("Música del iPhone") { GradientTile(gradient: Theme.deviceGradient, symbol: "iphone", cornerRadius: 10) }
            }
            NavigationLink(value: LibraryRoute.recent) {
                shortcut("Recientes") { GradientTile(gradient: Theme.recentGradient, symbol: "clock", cornerRadius: 10) }
            }
            NavigationLink(value: LibraryRoute.radio) {
                shortcut("Radio en directo") { GradientTile(gradient: Theme.radioGradient, symbol: "antenna.radiowaves.left.and.right", cornerRadius: 10) }
            }
            ForEach(sortedPlaylists.filter { $0.pinned }.prefix(4)) { list in
                NavigationLink(value: LibraryRoute.playlist(list.id)) {
                    shortcut(list.name) { PlaylistCover(playlist: list, cornerRadius: 10) }
                }
            }
            NavigationLink(value: LibraryRoute.spotify) {
                shortcut("Spotify") { GradientTile(gradient: Theme.spotifyGradient, symbol: "dot.radiowaves.left.and.right", cornerRadius: 10) }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private func shortcut<Art: View>(_ title: String, @ViewBuilder art: () -> Art) -> some View {
        HStack(spacing: 10) {
            art()
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
        }
        .padding(6)
        .panel(cornerRadius: 14)
        .contentShape(Rectangle())
    }

    // MARK: - Secciones

    private var mixSection: some View {
        carousel("Tu mezcla", eyebrow: "Hecho para ti") {
            Button {
                player.play(mix, startAt: 0, from: "Tu mezcla")
            } label: {
                MediaCard(title: "Reproducir mezcla", subtitle: Theme.songs(mix.count)) {
                    ZStack {
                        GradientTile(gradient: Theme.likedGradient, symbol: "sparkles", cornerRadius: 0)
                        if let seed = mixSeed {
                            Text("Basada en\n\(seed.title)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(3)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                                .padding(10)
                        }
                    }
                }
            }
            ForEach(Array(mix.prefix(15).enumerated()), id: \.element.id) { i, item in
                Button {
                    player.play(mix, startAt: i, from: "Tu mezcla")
                } label: {
                    MediaCard(title: item.title, subtitle: item.artist) {
                        ItemArtwork(item: item, cornerRadius: 0)
                    }
                }
                .contextMenu { ItemMenuItems(item: item) }
            }
        }
    }

    private var youtubeSection: some View {
        let items = youtubeItems
        return carousel("Desde YouTube", eyebrow: "Lo que has escuchado", route: .youtube) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                Button {
                    player.play(items, startAt: i, from: "Desde YouTube")
                } label: {
                    MediaCard(title: item.title, subtitle: item.artist.isEmpty ? "YouTube" : item.artist,
                              width: 196, aspect: 16 / 9) {
                        ItemArtwork(item: item, cornerRadius: 0)
                            .overlay(alignment: .bottomLeading) {
                                Image(systemName: "play.rectangle.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(6)
                                    .background(.black.opacity(0.45), in: Capsule())
                                    .padding(8)
                            }
                    }
                }
                .contextMenu { ItemMenuItems(item: item) }
            }
        }
    }

    private var playlistsSection: some View {
        carousel("Tus playlists", eyebrow: "Biblioteca") {
            Button { Prompt.newPlaylist() } label: {
                MediaCard(title: "Nueva playlist", subtitle: "iPhone, YouTube, SoundCloud…") {
                    ZStack {
                        Theme.surface
                        Circle()
                            .strokeBorder(Theme.accentGradient, lineWidth: 1.2)
                            .frame(width: 58, height: 58)
                        Image(systemName: "plus")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.white)
                    }
                }
            }
            ForEach(sortedPlaylists) { list in
                NavigationLink(value: LibraryRoute.playlist(list.id)) {
                    MediaCard(title: list.name, subtitle: Theme.songs(list.items.count)) {
                        PlaylistCover(playlist: list, cornerRadius: 0)
                    }
                }
            }
        }
    }

    private var recentSection: some View {
        let recent = Array(user.recent.prefix(15))
        return carousel("Escuchado recientemente", eyebrow: "Historial") {
            ForEach(Array(recent.enumerated()), id: \.element.id) { i, item in
                Button {
                    player.play(user.recent, startAt: i, from: "Escuchado recientemente")
                } label: {
                    MediaCard(title: item.title, subtitle: item.artist.isEmpty ? item.kind.label : item.artist,
                              circle: item.isLive) {
                        ItemArtwork(item: item, cornerRadius: 0)
                    }
                }
                .contextMenu { ItemMenuItems(item: item) }
            }
        }
    }

    private var statsCard: some View {
        let week = user.seconds(lastDays: 7)
        let topArtist = user.topArtists.first?.name
        return NavigationLink(value: LibraryRoute.stats) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Eyebrow(text: "Últimos 7 días", color: Theme.accent)
                    Text(week > 0 ? Theme.duration(week) : "Tu resumen")
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(week > 0
                         ? (topArtist.map { "Artista top: \($0)" } ?? "Escuchados esta semana")
                         : "Minutos, canciones y artistas, cuando quieras")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                Spacer()
                WeekBars(values: (0..<7).reversed().map { user.seconds(onDayBack: $0) })
                    .frame(width: 96, height: 46)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(16)
            .background {
                ZStack {
                    Theme.surface
                    RadialGradient(colors: [Theme.violet.opacity(0.35), .clear],
                                   center: .topTrailing, startRadius: 0, endRadius: 220)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.6))
            .padding(.horizontal, 16)
        }
        .buttonStyle(.plain)
    }

    private var radioSection: some View {
        carousel("Radios populares", eyebrow: "En directo") {
            ForEach(Array(radios.prefix(15).enumerated()), id: \.element.id) { i, item in
                Button {
                    player.play(radios, startAt: i, from: "Radios populares")
                } label: {
                    MediaCard(title: item.title, subtitle: item.artist, width: 112, circle: true) {
                        ItemArtwork(item: item, cornerRadius: 0)
                    }
                }
                .contextMenu { ItemMenuItems(item: item) }
            }
        }
    }

    private var genresSection: some View {
        carousel("Explora géneros", eyebrow: "Descubrir") {
            ForEach(Theme.genres) { genre in
                Button { app.search(genre.query) } label: {
                    GenreCard(genre: genre)
                        .frame(width: 140, height: 140)
                }
            }
        }
    }

    private var albumsSection: some View {
        carousel("De tu iPhone", eyebrow: "Álbumes") {
            ForEach(library.albums.prefix(20)) { album in
                NavigationLink(value: LibraryRoute.group(album)) {
                    MediaCard(title: album.title, subtitle: album.subtitle) {
                        if let first = album.tracks.first {
                            TrackThumb(track: first, cornerRadius: 0)
                        }
                    }
                }
            }
        }
    }

    private var artistsSection: some View {
        carousel("Tus artistas", eyebrow: "iPhone") {
            ForEach(library.artists.prefix(20)) { artist in
                NavigationLink(value: LibraryRoute.group(artist)) {
                    MediaCard(title: artist.title, subtitle: "Artista", width: 112, circle: true) {
                        if let first = artist.tracks.first {
                            TrackThumb(track: first, cornerRadius: 0)
                        }
                    }
                }
            }
        }
    }

    private func carousel<Content: View>(_ title: String, eyebrow: String? = nil, route: LibraryRoute? = nil,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom) {
                SectionTitle(text: title, eyebrow: eyebrow)
                if let route {
                    NavigationLink(value: route) {
                        Text("Ver todo")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.trailing, 16)
                    }
                    .buttonStyle(.plain)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    content()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .buttonStyle(.plain)
            }
        }
    }
}

/// Siete barras finas con los minutos de cada día (la de hoy, iluminada).
struct WeekBars: View {
    let values: [Double]

    var body: some View {
        let top = max(values.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                let isToday = i == values.count - 1
                Capsule()
                    .fill(isToday ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.white.opacity(0.22)))
                    .frame(width: 8, height: max(4, CGFloat(v / top) * 46))
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

/// Tarjeta "Continuar escuchando": observa el reproductor por su cuenta.
private struct ResumeCard: View {
    let item: MediaItem
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var user: UserLibrary
    @EnvironmentObject private var player: Player

    var body: some View {
        let isCurrent = player.current?.id == item.id
        return Button {
            if isCurrent {
                if player.isPlaying { app.showNowPlaying = true } else { player.togglePlayPause() }
            } else {
                player.play(user.recent, startAt: 0, from: "Continuar escuchando")
            }
        } label: {
            HStack(spacing: 14) {
                ItemArtwork(item: item, cornerRadius: item.isLive ? 34 : 12)
                    .frame(width: 68, height: 68)
                    .overlay(RoundedRectangle(cornerRadius: item.isLive ? 34 : 12, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.6))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: item.kind.icon)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(item.kind.color)
                        Eyebrow(text: isCurrent && player.isPlaying ? "Sonando ahora" : "Continuar escuchando",
                                color: Theme.accent)
                    }
                    Text(item.title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(item.artist.isEmpty ? item.kind.label : item.artist)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if isCurrent && player.isPlaying {
                    EqualizerBars(animating: true).padding(.trailing, 10)
                } else {
                    ZStack {
                        Circle().fill(Theme.gradient)
                        Image(systemName: "play.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.black.opacity(0.85))
                            .offset(x: 1.5)
                    }
                    .frame(width: 44, height: 44)
                }
            }
            .padding(12)
            .background {
                ZStack {
                    Theme.surface
                    LinearGradient(colors: [item.kind.color.opacity(0.18), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .contextMenu { ItemMenuItems(item: item) }
        .padding(.horizontal, 16)
    }
}
