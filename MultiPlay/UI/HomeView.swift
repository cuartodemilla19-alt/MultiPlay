import SwiftUI

/// Pestaña Inicio: saludo, accesos rápidos, escuchado recientemente, géneros y tus álbumes.
struct HomeView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var youtube: YouTubeController

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    header
                    shortcuts
                    if !youtube.recent.isEmpty { recentSection }
                    genresSection
                    if !library.albums.isEmpty { albumsSection }
                    if !youtube.liked.isEmpty { likedSection }
                    if !library.artists.isEmpty { artistsSection }
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(backdrop.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .withMiniPlayer()
            .navigationDestination(for: LibraryRoute.self) { RouteView(route: $0) }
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
            Spacer()
            Button { app.tab = .search } label: {
                Image(systemName: "magnifyingglass")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
            }
        }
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
            NavigationLink(value: LibraryRoute.spotify) {
                shortcut("Spotify") { GradientTile(gradient: Theme.spotifyGradient, symbol: "dot.radiowaves.left.and.right", cornerRadius: 0) }
            }
            ForEach(Array(youtube.recent.prefix(4).enumerated()), id: \.element.id) { i, song in
                Button {
                    youtube.play(youtube.recent, startAt: i, from: "Escuchado recientemente")
                } label: {
                    shortcut(song.title) { RemoteArtwork(url: song.thumbnailURL, cornerRadius: 0) }
                }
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

    // MARK: - Carruseles

    private var recentSection: some View {
        carousel("Escuchado recientemente") {
            ForEach(Array(youtube.recent.prefix(15).enumerated()), id: \.element.id) { i, song in
                Button {
                    youtube.play(youtube.recent, startAt: i, from: "Escuchado recientemente")
                } label: {
                    MediaCard(title: song.title, subtitle: song.artist) {
                        RemoteArtwork(url: song.thumbnailURL, cornerRadius: 0)
                    }
                }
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

    private var likedSection: some View {
        carousel("Tus Me gusta") {
            ForEach(Array(youtube.liked.prefix(15).enumerated()), id: \.element.id) { i, song in
                Button {
                    youtube.play(youtube.liked, startAt: i, from: "Canciones que te gustan")
                } label: {
                    MediaCard(title: song.title, subtitle: song.artist) {
                        RemoteArtwork(url: song.thumbnailURL, cornerRadius: 0)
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
