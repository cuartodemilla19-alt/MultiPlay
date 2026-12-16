import SwiftUI
import UniformTypeIdentifiers

/// Pestaña "Tu biblioteca": listas, álbumes, artistas y canciones.
struct LibraryView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case liked = "Me gusta"
        case songs = "Canciones"
        case albums = "Álbumes"
        case artists = "Artistas"
        case imported = "Importadas"
        var id: String { rawValue }
    }

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var youtube: YouTubeController
    @EnvironmentObject private var local: LocalPlayer
    @EnvironmentObject private var router: AudioRouter
    @State private var filter: Filter?
    @State private var importing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    chips
                    content
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .refreshable { library.reload() }
            .background(Theme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .withMiniPlayer()
            .navigationDestination(for: LibraryRoute.self) { RouteView(route: $0) }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [.audio],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    library.importFiles(urls)
                    filter = .imported
                }
            }
            .task {
                if library.deviceAccess == .notDetermined { library.requestDeviceAccess() }
            }
        }
    }

    // MARK: - Cabecera y filtros

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 34, height: 34)
                .background(Theme.gradient, in: Circle())
            Text("Tu biblioteca")
                .font(.title.bold())
                .foregroundStyle(.white)
            Spacer()
            Button { importing = true } label: {
                Image(systemName: "plus")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 16)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if filter != nil {
                    Button { withAnimation { filter = nil } } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.1), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                ForEach(Filter.allCases) { f in
                    if filter == nil || filter == f {
                        Chip(title: f.rawValue, selected: filter == f) {
                            withAnimation { filter = (filter == f ? nil : f) }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Contenido

    @ViewBuilder
    private var content: some View {
        switch filter {
        case .none: overview
        case .liked: likedList
        case .songs: songsList(library.allTracks, title: "Canciones", allowsDelete: false)
        case .albums: albumsGrid
        case .artists: artistsList
        case .imported: songsList(library.tracks, title: "Importadas", allowsDelete: true)
        }
    }

    private var overview: some View {
        VStack(spacing: 4) {
            NavigationLink(value: LibraryRoute.liked) {
                row(title: "Canciones que te gustan",
                    subtitle: "Lista · \(Theme.songs(youtube.liked.count))",
                    pinned: true) {
                    GradientTile(gradient: Theme.likedGradient, symbol: "heart.fill")
                }
            }
            NavigationLink(value: LibraryRoute.allSongs) {
                row(title: "Música del iPhone",
                    subtitle: library.deviceAccess == .authorized
                        ? "Lista · \(Theme.songs(library.deviceTracks.count))"
                        : "Toca para permitir el acceso",
                    pinned: true) {
                    GradientTile(gradient: Theme.deviceGradient, symbol: "iphone")
                }
            }
            NavigationLink(value: LibraryRoute.recent) {
                row(title: "Escuchado recientemente",
                    subtitle: "Lista · \(Theme.songs(youtube.recent.count))",
                    pinned: true) {
                    GradientTile(gradient: Theme.recentGradient, symbol: "clock.fill")
                }
            }
            NavigationLink(value: LibraryRoute.imported) {
                row(title: "Importadas",
                    subtitle: "Archivos · \(Theme.songs(library.tracks.count))",
                    pinned: false) {
                    GradientTile(gradient: Theme.importedGradient, symbol: "square.and.arrow.down.fill")
                }
            }
            NavigationLink(value: LibraryRoute.spotify) {
                row(title: "Spotify", subtitle: "Control de la app de Spotify", pinned: false) {
                    GradientTile(gradient: Theme.spotifyGradient, symbol: "dot.radiowaves.left.and.right")
                }
            }
            ForEach(library.albums) { album in
                NavigationLink(value: LibraryRoute.group(album)) {
                    row(title: album.title, subtitle: "Álbum · \(album.subtitle)", pinned: false) {
                        if let first = album.tracks.first { TrackThumb(track: first) }
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private func row<Art: View>(title: String, subtitle: String, pinned: Bool,
                                @ViewBuilder art: () -> Art) -> some View {
        HStack(spacing: 12) {
            art().frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if pinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(Theme.accent)
                    }
                    Text(subtitle).lineLimit(1)
                }
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    // MARK: - Listas filtradas

    private var likedList: some View {
        VStack(alignment: .leading, spacing: 4) {
            if youtube.liked.isEmpty {
                emptyText("Toca ··· en una canción de YouTube y elige «Añadir a Me gusta».")
            }
            ForEach(Array(youtube.liked.enumerated()), id: \.element.id) { i, song in
                SongRow(song: song,
                        isCurrent: router.active == .youtube && youtube.current?.id == song.id,
                        isPlaying: youtube.isPlaying) {
                    youtube.play(youtube.liked, startAt: i, from: "Canciones que te gustan")
                }
            }
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func songsList(_ tracks: [Track], title: String, allowsDelete: Bool) -> some View {
        if !allowsDelete && library.deviceAccess != .authorized {
            AccessCard()
        }
        VStack(alignment: .leading, spacing: 4) {
            if tracks.isEmpty {
                emptyText(allowsDelete
                          ? "Pulsa + para importar MP3, M4A, FLAC, WAV… desde Archivos, iCloud Drive o una memoria USB."
                          : "No hay canciones en la app Música de este iPhone.")
            } else {
                HStack(spacing: 14) {
                    Text(Theme.songs(tracks.count))
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                    Spacer()
                    Button { local.play(queue: tracks.shuffled(), startAt: 0, from: title) } label: {
                        Image(systemName: "shuffle").font(.title3).foregroundStyle(.white)
                    }
                    PlayCircleButton(isPlaying: false, size: 46) {
                        local.play(queue: tracks, startAt: 0, from: title)
                    }
                }
                .buttonStyle(.plain)
                .padding(.bottom, 6)
            }
            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                TrackRow(track: track,
                         isCurrent: router.active == .local && local.current == track,
                         isPlaying: local.isPlaying) {
                    local.play(queue: tracks, startAt: i, from: title)
                }
                .deletable(allowsDelete) { library.delete(track) }
            }
        }
        .padding(.horizontal, 16)
    }

    private var albumsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
            ForEach(library.albums) { album in
                NavigationLink(value: LibraryRoute.group(album)) {
                    VStack(alignment: .leading, spacing: 6) {
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                if let first = album.tracks.first { TrackThumb(track: first, cornerRadius: 6) }
                            }
                        Text(album.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(album.subtitle)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private var artistsList: some View {
        VStack(spacing: 4) {
            ForEach(library.artists) { artist in
                NavigationLink(value: LibraryRoute.group(artist)) {
                    HStack(spacing: 12) {
                        Group {
                            if let first = artist.tracks.first { TrackThumb(track: first, cornerRadius: 32) }
                        }
                        .frame(width: 64, height: 64)
                        .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text(artist.title).font(.body.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                            Text("Artista · \(artist.subtitle)").font(.subheadline).foregroundStyle(Theme.secondaryText)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private func emptyText(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 16)
    }
}

/// Tarjeta para pedir acceso a la música del iPhone.
struct AccessCard: View {
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        let undecided = library.deviceAccess == .notDetermined
        VStack(spacing: 12) {
            Image(systemName: "music.note.house.fill")
                .font(.system(size: 40))
                .foregroundStyle(Theme.gradient)
            Text("Tu música del iPhone").font(.headline).foregroundStyle(.white)
            Text(undecided
                 ? "Permite el acceso para ver las canciones de la app Música."
                 : "Activa el acceso en Ajustes → MultiPlay → Contenido multimedia y Apple Music.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
            Button(undecided ? "Permitir acceso" : "Abrir Ajustes") {
                if undecided {
                    library.requestDeviceAccess()
                } else if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.black)
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
            .background(Color.white, in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 16)
    }
}
