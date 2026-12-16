import SwiftUI

/// Destinos de navegación de Inicio y Biblioteca.
struct RouteView: View {
    let route: LibraryRoute
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var youtube: YouTubeController

    var body: some View {
        switch route {
        case .group(let group):
            LocalCollectionView(title: group.title,
                                subtitle: group.kind == .album
                                    ? "Álbum · \(group.subtitle)"
                                    : "Artista · \(Theme.songs(group.tracks.count))",
                                tracks: group.tracks,
                                header: group.kind == .album ? .album : .artist)
        case .allSongs:
            LocalCollectionView(title: "Música del iPhone",
                                subtitle: Theme.songs(library.deviceTracks.count),
                                tracks: library.deviceTracks,
                                header: .tile(Theme.deviceGradient, "iphone"),
                                needsAccess: true)
        case .imported:
            LocalCollectionView(title: "Importadas",
                                subtitle: Theme.songs(library.tracks.count),
                                tracks: library.tracks,
                                header: .tile(Theme.importedGradient, "square.and.arrow.down.fill"),
                                allowsDelete: true)
        case .liked:
            YouTubeCollectionView(title: "Canciones que te gustan",
                                  songs: youtube.liked,
                                  gradient: Theme.likedGradient,
                                  symbol: "heart.fill",
                                  emptyText: "Toca ··· en una canción y elige «Añadir a Me gusta».")
        case .recent:
            YouTubeCollectionView(title: "Escuchado recientemente",
                                  songs: youtube.recent,
                                  gradient: Theme.recentGradient,
                                  symbol: "clock.fill",
                                  emptyText: "Aquí aparecerán las canciones de YouTube que escuches.")
        case .spotify:
            SpotifyView()
        }
    }
}

// MARK: - Cabecera común (carátula grande, título y botones)

private struct CollectionHeader<Art: View>: View {
    let title: String
    let subtitle: String
    let tint: Color
    var circleArt = false
    let canPlay: Bool
    let onPlay: () -> Void
    let onShuffle: () -> Void
    @ViewBuilder let art: () -> Art

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            art()
                .frame(width: 230, height: 230)
                .clipShape(RoundedRectangle(cornerRadius: circleArt ? 115 : 6, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            Text(title)
                .font(.title.bold())
                .foregroundStyle(.white)
                .lineLimit(2)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
            HStack(spacing: 18) {
                Spacer()
                Button(action: onShuffle) {
                    Image(systemName: "shuffle").font(.title2).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                PlayCircleButton(isPlaying: false, size: 56, action: onPlay)
            }
            .disabled(!canPlay)
            .opacity(canPlay ? 1 : 0.4)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .background(
            LinearGradient(colors: [tint, Theme.background], startPoint: .top, endPoint: .bottom)
                .padding(.top, -400)
        )
    }
}

// MARK: - Colección local (álbum, artista, Música del iPhone, Importadas)

struct LocalCollectionView: View {
    enum Header {
        case album
        case artist
        case tile(LinearGradient, String)
    }

    let title: String
    let subtitle: String
    let tracks: [Track]
    var header: Header = .album
    var allowsDelete = false
    var needsAccess = false

    @EnvironmentObject private var player: LocalPlayer
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var library: LibraryStore
    @State private var cover: UIImage?

    private var isAlbum: Bool {
        if case .album = header { return true }
        return false
    }

    private var isArtist: Bool {
        if case .artist = header { return true }
        return false
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                CollectionHeader(title: title,
                                 subtitle: subtitle,
                                 tint: headerTint,
                                 circleArt: isArtist,
                                 canPlay: !tracks.isEmpty,
                                 onPlay: { player.play(queue: tracks, startAt: 0, from: title) },
                                 onShuffle: { player.play(queue: tracks.shuffled(), startAt: 0, from: title) }) {
                    headerArt
                }
                if needsAccess && library.deviceAccess != .authorized {
                    AccessCard().padding(.vertical, 8)
                }
                if tracks.isEmpty && !(needsAccess && library.deviceAccess != .authorized) {
                    Text(allowsDelete
                         ? "Pulsa + en Tu biblioteca para importar archivos de audio."
                         : "No hay canciones.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(16)
                }
                ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                    TrackRow(track: track,
                             isCurrent: router.active == .local && player.current == track,
                             isPlaying: player.isPlaying,
                             number: isAlbum ? (track.trackNumber > 0 ? track.trackNumber : i + 1) : nil) {
                        player.play(queue: tracks, startAt: i, from: title)
                    }
                    .deletable(allowsDelete) { library.delete(track) }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 24)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .withMiniPlayer()
        .task(id: tracks.first?.id) {
            guard let first = tracks.first else { return }
            switch header {
            case .album, .artist: cover = await first.loadArtwork()
            case .tile: break
            }
        }
    }

    private var headerTint: Color {
        switch header {
        case .album, .artist: return ArtworkPalette.color(for: cover)
        case .tile: return Theme.elevated
        }
    }

    @ViewBuilder
    private var headerArt: some View {
        switch header {
        case .album, .artist:
            ArtworkView(image: cover, placeholder: "music.note", cornerRadius: 0)
        case .tile(let gradient, let symbol):
            GradientTile(gradient: gradient, symbol: symbol, cornerRadius: 0)
        }
    }
}

// MARK: - Colección de YouTube (Me gusta, recientes)

struct YouTubeCollectionView: View {
    let title: String
    let songs: [YouTubeSong]
    let gradient: LinearGradient
    let symbol: String
    let emptyText: String

    @EnvironmentObject private var youtube: YouTubeController
    @EnvironmentObject private var router: AudioRouter

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                CollectionHeader(title: title,
                                 subtitle: Theme.songs(songs.count),
                                 tint: Theme.indigo.opacity(0.6),
                                 canPlay: !songs.isEmpty,
                                 onPlay: { youtube.play(songs, startAt: 0, from: title) },
                                 onShuffle: { youtube.play(songs.shuffled(), startAt: 0, from: title) }) {
                    GradientTile(gradient: gradient, symbol: symbol, cornerRadius: 0)
                }
                if songs.isEmpty {
                    Text(emptyText)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(16)
                }
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                    SongRow(song: song,
                            isCurrent: router.active == .youtube && youtube.current?.id == song.id,
                            isPlaying: youtube.isPlaying) {
                        youtube.play(songs, startAt: i, from: title)
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 24)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .withMiniPlayer()
    }
}
