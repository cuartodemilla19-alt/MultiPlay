import SwiftUI
import UniformTypeIdentifiers

/// Pestaña "Tu biblioteca": playlists mezcladas, Me gusta, música del iPhone, álbumes y artistas.
struct LibraryView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case playlists = "Playlists"
        case songs = "Canciones"
        case albums = "Álbumes"
        case artists = "Artistas"
        case imported = "Importadas"
        var id: String { rawValue }
    }

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var user: UserLibrary
    @EnvironmentObject private var player: Player
    @State private var filter: Filter?
    @State private var importing = false
    @State private var showLink = false
    @State private var path = NavigationPath()

    private var sortedPlaylists: [Playlist] {
        user.playlists.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            return a.updated > b.updated
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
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
            .auroraBackground()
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
            .sheet(isPresented: $showLink) { AddLinkSheet().appEnvironment() }
            .task {
                if library.deviceAccess == .notDetermined { library.requestDeviceAccess() }
            }
        }
    }

    // MARK: - Cabecera y filtros

    private var header: some View {
        HStack(alignment: .bottom, spacing: 12) {
            ScreenTitle(eyebrow: "\(user.playlists.count) playlists · \(user.liked.count) me gusta",
                        title: "Biblioteca")
            Spacer()
            Menu {
                Button {
                    Prompt.newPlaylist { list in path.append(LibraryRoute.playlist(list.id)) }
                } label: {
                    Label("Nueva playlist", systemImage: "music.note.list")
                }
                Button { showLink = true } label: {
                    Label("Añadir desde un enlace", systemImage: "link")
                }
                Button { importing = true } label: {
                    Label("Importar archivos de audio", systemImage: "square.and.arrow.down")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Theme.surface, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.accentGradient, lineWidth: 0.9))
                    .shadow(color: Theme.accent.opacity(0.35), radius: 8)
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
        case .playlists: playlistsList
        case .songs: songsList(library.allTracks, title: "Canciones", imported: false)
        case .albums: albumsGrid
        case .artists: artistsList
        case .imported: songsList(library.tracks, title: "Importadas", imported: true)
        }
    }

    private var overview: some View {
        VStack(spacing: 4) {
            NavigationLink(value: LibraryRoute.liked) {
                row(title: "Canciones que te gustan",
                    subtitle: "Playlist · \(Theme.songs(user.liked.count))",
                    pinned: true) {
                    GradientTile(gradient: Theme.likedGradient, symbol: "heart.fill")
                }
            }
            NavigationLink(value: LibraryRoute.recent) {
                row(title: "Escuchado recientemente",
                    subtitle: "Historial · \(Theme.songs(user.recent.count))",
                    pinned: true) {
                    GradientTile(gradient: Theme.recentGradient, symbol: "clock.fill")
                }
            }
            let youtube = user.youtubeHistory()
            if !youtube.isEmpty {
                NavigationLink(value: LibraryRoute.youtube) {
                    row(title: "Escuchado en YouTube",
                        subtitle: "Historial · \(Theme.songs(youtube.count))",
                        pinned: true) {
                        GradientTile(gradient: Theme.youtubeGradient, symbol: "play.rectangle.fill")
                    }
                }
            }
            ForEach(sortedPlaylists) { list in
                playlistRow(list)
            }
            NavigationLink(value: LibraryRoute.allSongs) {
                row(title: "Música del iPhone",
                    subtitle: library.deviceAccess == .authorized
                        ? "App Música · \(Theme.songs(library.deviceTracks.count))"
                        : "Toca para permitir el acceso",
                    pinned: false) {
                    GradientTile(gradient: Theme.deviceGradient, symbol: "iphone")
                }
            }
            NavigationLink(value: LibraryRoute.imported) {
                row(title: "Importadas",
                    subtitle: "Archivos · \(Theme.songs(library.tracks.count))",
                    pinned: false) {
                    GradientTile(gradient: Theme.importedGradient, symbol: "square.and.arrow.down.fill")
                }
            }
            NavigationLink(value: LibraryRoute.radio) {
                row(title: "Radio en directo", subtitle: "Emisoras de todo el mundo", pinned: false) {
                    GradientTile(gradient: Theme.radioGradient, symbol: "antenna.radiowaves.left.and.right")
                }
            }
            NavigationLink(value: LibraryRoute.stats) {
                row(title: "Tus estadísticas", subtitle: "Minutos, canciones y artistas", pinned: false) {
                    GradientTile(gradient: Theme.statsGradient, symbol: "chart.bar.fill")
                }
            }
            if !user.hidden.isEmpty {
                NavigationLink(value: LibraryRoute.hidden) {
                    row(title: "Canciones ocultas", subtitle: Theme.songs(user.hidden.count), pinned: false) {
                        GradientTile(gradient: Theme.hiddenGradient, symbol: "eye.slash.fill")
                    }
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

    private func playlistRow(_ list: Playlist) -> some View {
        NavigationLink(value: LibraryRoute.playlist(list.id)) {
            row(title: list.name,
                subtitle: "Playlist · \(Theme.songs(list.items.count))",
                pinned: list.pinned) {
                PlaylistCover(playlist: list)
            }
        }
        .contextMenu {
            Button { player.play(list.items, from: list.name) } label: {
                Label("Reproducir", systemImage: "play.fill")
            }
            .disabled(list.items.isEmpty)
            Button { user.togglePin(list.id) } label: {
                Label(list.pinned ? "Desfijar" : "Fijar", systemImage: list.pinned ? "pin.slash" : "pin")
            }
            Button {
                Prompt.text(title: "Renombrar playlist", placeholder: "Nombre", initial: list.name, action: "Guardar") {
                    user.rename(list.id, to: $0)
                }
            } label: { Label("Renombrar", systemImage: "pencil") }
            Button(role: .destructive) {
                Prompt.confirm(title: "¿Eliminar «\(list.name)»?", message: "Se borrará la playlist (no las canciones).",
                               action: "Eliminar") { user.deletePlaylist(list.id) }
            } label: { Label("Eliminar", systemImage: "trash") }
        }
    }

    private func row<Art: View>(title: String, subtitle: String, pinned: Bool,
                                @ViewBuilder art: () -> Art) -> some View {
        HStack(spacing: 14) {
            art()
                .frame(width: 58, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.6))
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.accent)
                    }
                    Text(subtitle).lineLimit(1)
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    // MARK: - Listas filtradas

    private var playlistsList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                Prompt.newPlaylist { list in path.append(LibraryRoute.playlist(list.id)) }
            } label: {
                row(title: "Nueva playlist", subtitle: "Mezcla iPhone, YouTube, SoundCloud y radio", pinned: false) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4).fill(Theme.surface)
                        Image(systemName: "plus").font(.title.weight(.semibold)).foregroundStyle(.white)
                    }
                }
            }
            ForEach(sortedPlaylists) { list in
                playlistRow(list)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func songsList(_ tracks: [Track], title: String, imported: Bool) -> some View {
        if !imported && library.deviceAccess != .authorized {
            AccessCard()
        }
        let items = MediaItem.list(tracks)
        LazyVStack(alignment: .leading, spacing: 4) {
            if items.isEmpty {
                emptyText(imported
                          ? "Pulsa + para importar MP3, M4A, FLAC, WAV… desde Archivos, iCloud Drive o una memoria USB."
                          : "No hay canciones en la app Música de este iPhone.")
            } else {
                HStack(spacing: 14) {
                    Text(Theme.songs(items.count))
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                    Spacer()
                    Button { player.play(items, from: title, shuffled: true) } label: {
                        Image(systemName: "shuffle").font(.title3).foregroundStyle(.white)
                    }
                    PlayCircleButton(isPlaying: false, size: 46) {
                        player.play(items, from: title, shuffled: false)
                    }
                }
                .buttonStyle(.plain)
                .padding(.bottom, 6)
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                ItemRow(item: item) {
                    player.play(items, startAt: i, from: title)
                }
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
        LazyVStack(spacing: 4) {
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
        .panel(cornerRadius: 16)
        .padding(.horizontal, 16)
    }
}
