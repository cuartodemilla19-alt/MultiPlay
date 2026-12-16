import SwiftUI

/// Pestaña Inicio: saludo, accesos rápidos, playlists, recientes, resumen, radios y géneros.
struct HomeView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var user: UserLibrary
    @EnvironmentObject private var player: Player
    @State private var showSettings = false
    @State private var radios: [MediaItem] = []

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    private var sortedPlaylists: [Playlist] {
        user.playlists.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            return a.updated > b.updated
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    header
                    shortcuts
                    playlistsSection
                    if !user.recent.isEmpty { recentSection }
                    statsCard
                    if !radios.isEmpty { radioSection }
                    genresSection
                    if !library.albums.isEmpty { albumsSection }
                    if !library.artists.isEmpty { artistsSection }
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(backdrop.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .withMiniPlayer()
            .navigationDestination(for: LibraryRoute.self) { RouteView(route: $0) }
            .sheet(isPresented: $showSettings) { SettingsView().appEnvironment() }
            .task {
                if radios.isEmpty { radios = (try? await RadioBrowser.popular()) ?? [] }
            }
        }
    }

    private var backdrop: some View {
        ZStack(alignment: .top) {
            Theme.background
            LinearGradient(colors: [Theme.indigo.opacity(0.45), Theme.background.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 320)
        }
    }

    // MARK: - Cabecera

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 34, height: 34)
                .background(Theme.gradient, in: Circle())
            Text(Theme.greeting())
                .font(.title.bold())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer()
            NavigationLink(value: LibraryRoute.stats) {
                Image(systemName: "chart.bar.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 40)
            }
            Button { showSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 40)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    // MARK: - Accesos rápidos (cuadrícula 2 columnas)

    private var shortcuts: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            NavigationLink(value: LibraryRoute.liked) {
                shortcut("Canciones que te gustan") { GradientTile(gradient: Theme.likedGradient, symbol: "heart.fill", cornerRadius: 0) }
            }
            NavigationLink(value: LibraryRoute.allSongs) {
                shortcut("Música del iPhone") { GradientTile(gradient: Theme.deviceGradient, symbol: "iphone", cornerRadius: 0) }
            }
            NavigationLink(value: LibraryRoute.recent) {
                shortcut("Escuchado recientemente") { GradientTile(gradient: Theme.recentGradient, symbol: "clock.fill", cornerRadius: 0) }
            }
            NavigationLink(value: LibraryRoute.radio) {
                shortcut("Radio en directo") { GradientTile(gradient: Theme.radioGradient, symbol: "antenna.radiowaves.left.and.right", cornerRadius: 0) }
            }
            ForEach(sortedPlaylists.filter { $0.pinned }.prefix(4)) { list in
                NavigationLink(value: LibraryRoute.playlist(list.id)) {
                    shortcut(list.name) { PlaylistCover(playlist: list, cornerRadius: 0) }
                }
            }
            NavigationLink(value: LibraryRoute.spotify) {
                shortcut("Spotify") { GradientTile(gradient: Theme.spotifyGradient, symbol: "dot.radiowaves.left.and.right", cornerRadius: 0) }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private func shortcut<Art: View>(_ title: String, @ViewBuilder art: () -> Art) -> some View {
        HStack(spacing: 10) {
            art()
                .frame(width: 54, height: 54)
                .clipped()
            Text(title)
                .font(.footnote.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
        }
        .frame(height: 54)
        .background(Color.white.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .contentShape(Rectangle())
    }

    // MARK: - Secciones

    private var playlistsSection: some View {
        carousel("Tus playlists") {
            Button { Prompt.newPlaylist() } label: {
                MediaCard(title: "Nueva playlist", subtitle: "iPhone, YouTube, SoundCloud…") {
                    ZStack {
                        Theme.surface
                        Image(systemName: "plus")
                            .font(.system(size: 44, weight: .semibold))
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
        return carousel("Escuchado recientemente") {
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
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 26, weight: .bold))
                    .frame(width: 54, height: 54)
                    .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tu resumen de la semana").font(.headline)
                    Text(week > 0
                         ? "\(Theme.duration(week)) escuchados" + (topArtist.map { " · Top: \($0)" } ?? "")
                         : "Tus minutos y artistas favoritos, cuando quieras")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.subheadline.weight(.bold))
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(Theme.statsGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 16)
        }
        .buttonStyle(.plain)
    }

    private var radioSection: some View {
        carousel("Radios populares") {
            ForEach(Array(radios.prefix(15).enumerated()), id: \.element.id) { i, item in
                Button {
                    player.play(radios, startAt: i, from: "Radios populares")
                } label: {
                    MediaCard(title: item.title, subtitle: item.artist, width: 120, circle: true) {
                        ItemArtwork(item: item, cornerRadius: 0)
                    }
                }
                .contextMenu { ItemMenuItems(item: item) }
            }
        }
    }

    private var genresSection: some View {
        carousel("Explora géneros") {
            ForEach(Theme.genres) { genre in
                Button { app.search(genre.query) } label: {
                    GenreCard(genre: genre)
                        .frame(width: 148, height: 148)
                }
            }
        }
    }

    private var albumsSection: some View {
        carousel("De tu iPhone") {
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
        carousel("Tus artistas") {
            ForEach(library.artists.prefix(20)) { artist in
                NavigationLink(value: LibraryRoute.group(artist)) {
                    MediaCard(title: artist.title, subtitle: "Artista", width: 120, circle: true) {
                        if let first = artist.tracks.first {
                            TrackThumb(track: first, cornerRadius: 0)
                        }
                    }
                }
            }
        }
    }

    private func carousel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    content()
                }
                .padding(.horizontal, 16)
                .buttonStyle(.plain)
            }
        }
    }
}
