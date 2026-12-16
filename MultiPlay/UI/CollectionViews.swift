import SwiftUI

/// Destinos de navegación de Inicio y Biblioteca.
struct RouteView: View {
    let route: LibraryRoute
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var user: UserLibrary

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
                                isImported: true)
        case .liked:
            ItemCollectionView(title: "Canciones que te gustan",
                               items: user.liked,
                               gradient: Theme.likedGradient,
                               symbol: "heart.fill",
                               emptyText: "Toca ♡ en cualquier canción (iPhone, YouTube, SoundCloud o radio) para guardarla aquí.")
        case .recent:
            ItemCollectionView(title: "Escuchado recientemente",
                               items: user.recent,
                               gradient: Theme.recentGradient,
                               symbol: "clock.fill",
                               emptyText: "Aquí aparecerá lo que escuches.",
                               onClear: { user.clearRecent() })
        case .hidden:
            ItemCollectionView(title: "Canciones ocultas",
                               items: user.hidden,
                               gradient: Theme.hiddenGradient,
                               symbol: "eye.slash.fill",
                               emptyText: "Oculta canciones desde su menú ··· para que no suenen en listas, aleatorio ni radio.")
        case .playlist(let id):
            PlaylistView(id: id)
        case .stats:
            StatsView()
        case .radio:
            RadioView()
        case .spotify:
            SpotifyView()
        case .youtube:
            ItemCollectionView(title: "Escuchado en YouTube",
                               items: user.youtubeHistory(),
                               gradient: Theme.youtubeGradient,
                               symbol: "play.rectangle.fill",
                               emptyText: "Lo que escuches en YouTube, desde Buscar o desde la pestaña YouTube, aparecerá aquí.")
        }
    }
}

// MARK: - Cabecera común (carátula grande, título y botones)

struct CollectionHeader<Art: View, Extra: View>: View {
    let title: String
    let subtitle: String
    let tint: Color
    var circleArt = false
    let canPlay: Bool
    let onPlay: () -> Void
    let onShuffle: () -> Void
    @ViewBuilder let art: () -> Art
    @ViewBuilder let extra: () -> Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let radius: CGFloat = circleArt ? 110 : 24
            art()
                .frame(width: 220, height: 220)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.6))
                .background {
                    RadialGradient(colors: [tint.opacity(0.75), tint.opacity(0.25), .clear],
                                   center: .center, startRadius: 70, endRadius: 200)
                        .frame(width: 400, height: 400)
                        .allowsHitTesting(false)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
                .padding(.bottom, 6)
            Text(title)
                .font(.system(size: 28, weight: .semibold))
                .tracking(-0.5)
                .foregroundStyle(.white)
                .lineLimit(2)
            Eyebrow(text: subtitle, color: Theme.secondaryText)
            HStack(spacing: 14) {
                extra()
                Spacer()
                Button(action: onShuffle) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Theme.surface, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .disabled(!canPlay)
                PlayCircleButton(isPlaying: false, size: 56, action: onPlay)
                    .disabled(!canPlay)
                    .opacity(canPlay ? 1 : 0.4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .background(
            LinearGradient(colors: [tint.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .padding(.top, -400)
        )
    }
}

extension CollectionHeader where Extra == EmptyView {
    init(title: String, subtitle: String, tint: Color, circleArt: Bool = false, canPlay: Bool,
         onPlay: @escaping () -> Void, onShuffle: @escaping () -> Void, @ViewBuilder art: @escaping () -> Art) {
        self.init(title: title, subtitle: subtitle, tint: tint, circleArt: circleArt, canPlay: canPlay,
                  onPlay: onPlay, onShuffle: onShuffle, art: art, extra: { EmptyView() })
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
    var needsAccess = false
    var isImported = false

    private var player: Player { .shared }
    @EnvironmentObject private var library: LibraryStore
    @State private var cover: UIImage?

    private var items: [MediaItem] { MediaItem.list(tracks) }

    private var isAlbum: Bool {
        if case .album = header { return true }
        return false
    }

    private var isArtist: Bool {
        if case .artist = header { return true }
        return false
    }

    var body: some View {
        let list = items
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                CollectionHeader(title: title,
                                 subtitle: subtitle,
                                 tint: headerTint,
                                 circleArt: isArtist,
                                 canPlay: !list.isEmpty,
                                 onPlay: { player.play(list, from: title, shuffled: false) },
                                 onShuffle: { player.play(list, from: title, shuffled: true) }) {
                    headerArt
                } extra: {
                    if !list.isEmpty {
                        Menu {
                            Button { Prompt.newPlaylist(with: list) } label: {
                                Label("Guardar como playlist nueva", systemImage: "plus")
                            }
                            AddAllToPlaylistMenu(items: list)
                        } label: {
                            Image(systemName: "text.badge.plus").font(.title2).foregroundStyle(.white)
                        }
                    }
                }
                if needsAccess && library.deviceAccess != .authorized {
                    AccessCard().padding(.vertical, 8)
                }
                if list.isEmpty && !(needsAccess && library.deviceAccess != .authorized) {
                    Text(isImported
                         ? "Pulsa + en Tu biblioteca para importar archivos de audio."
                         : "No hay canciones.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(16)
                }
                ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                    let track = tracks[i]
                    ItemRow(item: item,
                            number: isAlbum ? (track.trackNumber > 0 ? track.trackNumber : i + 1) : nil) {
                        player.play(list, startAt: i, from: title)
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 24)
        }
        .auroraBackground()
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

/// Submenú "Añadir todo a playlist".
struct AddAllToPlaylistMenu: View {
    let items: [MediaItem]
    @EnvironmentObject private var user: UserLibrary

    var body: some View {
        if !user.playlists.isEmpty {
            Menu {
                ForEach(user.playlists) { list in
                    Button(list.name) {
                        let added = user.add(items, to: list.id)
                        AppState.shared.toast(added == 0 ? "Ya estaban en «\(list.name)»"
                                              : "\(Theme.songs(added)) añadidas a «\(list.name)»")
                    }
                }
            } label: {
                Label("Añadir todo a una playlist", systemImage: "music.note.list")
            }
        }
    }
}

// MARK: - Lista de elementos (Me gusta, recientes, ocultas)

struct ItemCollectionView: View {
    let title: String
    let items: [MediaItem]
    let gradient: LinearGradient
    let symbol: String
    let emptyText: String
    var onClear: (() -> Void)? = nil

    private var player: Player { .shared }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                CollectionHeader(title: title,
                                 subtitle: Theme.songs(items.count),
                                 tint: Theme.indigo.opacity(0.6),
                                 canPlay: !items.isEmpty,
                                 onPlay: { player.play(items, from: title, shuffled: false) },
                                 onShuffle: { player.play(items, from: title, shuffled: true) }) {
                    GradientTile(gradient: gradient, symbol: symbol, cornerRadius: 0)
                } extra: {
                    if !items.isEmpty {
                        Menu {
                            Button { Prompt.newPlaylist(with: items) } label: {
                                Label("Guardar como playlist nueva", systemImage: "plus")
                            }
                            AddAllToPlaylistMenu(items: items)
                            if let onClear {
                                Button(role: .destructive) {
                                    Prompt.confirm(title: "¿Vaciar «\(title)»?", message: nil, action: "Vaciar", completion: onClear)
                                } label: {
                                    Label("Vaciar", systemImage: "trash")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis").font(.title2).foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                        }
                    }
                }
                if items.isEmpty {
                    Text(emptyText)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(16)
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    ItemRow(item: item) {
                        player.play(items, startAt: i, from: title)
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 24)
        }
        .auroraBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .withMiniPlayer()
    }
}

// MARK: - Playlist (mezcla de fuentes)

struct PlaylistView: View {
    let id: UUID

    private var player: Player { .shared }
    @EnvironmentObject private var user: UserLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var showAdd = false
    @State private var showLink = false
    @State private var editing = false

    var body: some View {
        if let list = user.playlist(id) {
            content(list)
        } else {
            Text("Esta playlist ya no existe.")
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .auroraBackground()
        }
    }

    private func content(_ list: Playlist) -> some View {
        let items = list.items
        return List {
            CollectionHeader(title: list.name,
                             subtitle: summary(list),
                             tint: Theme.indigo.opacity(0.55),
                             canPlay: !items.isEmpty,
                             onPlay: { player.play(items, from: list.name, shuffled: false) },
                             onShuffle: { player.play(items, from: list.name, shuffled: true) }) {
                PlaylistCover(playlist: list, cornerRadius: 0)
            } extra: {
                HStack(spacing: 18) {
                    Button { showAdd = true } label: {
                        Image(systemName: "plus.circle").font(.title2).foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    Menu {
                        playlistMenu(list)
                    } label: {
                        Image(systemName: "ellipsis").font(.title2).foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                    }
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if items.isEmpty {
                VStack(spacing: 12) {
                    Text("Tu playlist está vacía")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("Puedes mezclar música del iPhone, YouTube, SoundCloud, radios y enlaces.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                    Button { showAdd = true } label: {
                        Text("Añadir canciones")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 10)
                            .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                ItemRow(item: item, playlistID: id) {
                    player.play(items, startAt: i, from: list.name)
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 8))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            .onDelete { user.removeItems(at: $0, from: id) }
            .onMove { user.moveItems(from: $0, to: $1, in: id) }

            if !items.isEmpty {
                Button { showAdd = true } label: {
                    Label("Añadir canciones", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .padding(.vertical, 10)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(editing ? .active : .inactive))
        .auroraBackground()
        .navigationTitle(list.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if !items.isEmpty {
                    Button(editing ? "Listo" : "Ordenar") { withAnimation { editing.toggle() } }
                }
            }
        }
        .withMiniPlayer()
        .sheet(isPresented: $showAdd) { AddSongsSheet(playlistID: id).appEnvironment() }
        .sheet(isPresented: $showLink) { AddLinkSheet(playlistID: id).appEnvironment() }
    }

    @ViewBuilder
    private func playlistMenu(_ list: Playlist) -> some View {
        Button { showAdd = true } label: { Label("Añadir canciones", systemImage: "plus") }
        Button { showLink = true } label: { Label("Añadir desde un enlace", systemImage: "link") }
        Button { user.togglePin(id) } label: {
            Label(list.pinned ? "Desfijar" : "Fijar en Inicio", systemImage: list.pinned ? "pin.slash" : "pin")
        }
        Button {
            Prompt.text(title: "Renombrar playlist", placeholder: "Nombre", initial: list.name, action: "Guardar") {
                user.rename(id, to: $0)
            }
        } label: { Label("Renombrar", systemImage: "pencil") }
        if !list.items.isEmpty {
            Button {
                for item in list.items { player.addToQueue(item) }
            } label: { Label("Añadir todo a la cola", systemImage: "text.line.last.and.arrowtriangle.forward") }
        }
        Button(role: .destructive) {
            Prompt.confirm(title: "¿Eliminar «\(list.name)»?", message: "Se borrará la playlist (no las canciones).",
                           action: "Eliminar") {
                dismiss()
                user.deletePlaylist(id)
            }
        } label: { Label("Eliminar playlist", systemImage: "trash") }
    }

    private func summary(_ list: Playlist) -> String {
        var parts = [Theme.songs(list.items.count)]
        if list.totalDuration > 0 { parts.append(Theme.duration(list.totalDuration)) }
        let kinds = Set(list.items.map { $0.kind })
        if kinds.count > 1 {
            parts.append(MediaItem.Kind.allCases.filter { kinds.contains($0) }.map { $0.label }.joined(separator: " + "))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Añadir canciones a una playlist

struct AddSongsSheet: View {
    enum Source: String, CaseIterable, Identifiable {
        case search = "Buscar"
        case liked = "Me gusta"
        case recent = "Recientes"
        case iphone = "iPhone"
        case radio = "Radio"
        var id: String { rawValue }
    }

    let playlistID: UUID

    @EnvironmentObject private var user: UserLibrary
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var source: Source = .search
    @State private var query = ""
    @State private var results: [MediaItem] = []
    @State private var searching = false
    @State private var task: Task<Void, Never>?
    @State private var showLink = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Source.allCases) { s in
                            Chip(title: s.rawValue, selected: source == s) { source = s }
                        }
                        Chip(title: "Enlace…", selected: false) { showLink = true }
                    }
                    .padding(.horizontal, 16)
                }
                if source == .search || source == .iphone || source == .radio {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryText)
                        TextField(placeholder, text: $query)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .submitLabel(.search)
                            .onSubmit { runSearch(delay: 0) }
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondaryText)
                            }
                        }
                    }
                    .padding(10)
                    .panel(cornerRadius: 12)
                    .padding(.horizontal, 16)
                }
                List {
                    if searching {
                        HStack { Spacer(); ProgressView().tint(.white); Spacer() }
                            .listRowBackground(Color.clear)
                    }
                    ForEach(currentItems) { item in
                        row(item)
                            .listRowBackground(Color.clear)
                    }
                    if currentItems.isEmpty && !searching {
                        Text(emptyText)
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                            .listRowBackground(Color.clear)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .padding(.top, 8)
            .auroraBackground()
            .navigationTitle("Añadir a «\(user.playlist(playlistID)?.name ?? "playlist")»")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
            .onChange(of: query) { _ in runSearch(delay: 400_000_000) }
            .onChange(of: source) { _ in
                results = []
                runSearch(delay: 0)
            }
            .sheet(isPresented: $showLink) { AddLinkSheet(playlistID: playlistID).appEnvironment() }
        }
        .preferredColorScheme(.dark)
    }

    private var placeholder: String {
        switch source {
        case .iphone: return "Busca en tu iPhone"
        case .radio: return "Busca una emisora"
        default: return "Canción, artista o vídeo"
        }
    }

    private var emptyText: String {
        switch source {
        case .search: return query.isEmpty ? "Escribe para buscar en YouTube Music." : "Sin resultados."
        case .liked: return "Aún no tienes canciones en Me gusta."
        case .recent: return "Aún no has escuchado nada."
        case .iphone: return library.deviceAccess == .authorized || !library.tracks.isEmpty
            ? "Sin resultados." : "Permite el acceso a tu música en Tu biblioteca."
        case .radio: return "Sin emisoras."
        }
    }

    private var currentItems: [MediaItem] {
        switch source {
        case .search, .radio: return results
        case .liked: return user.liked
        case .recent: return user.recent
        case .iphone:
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let tracks = q.isEmpty ? library.allTracks : library.allTracks.filter {
                $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q) ||
                $0.album.localizedCaseInsensitiveContains(q)
            }
            return MediaItem.list(Array(tracks.prefix(200)))
        }
    }

    private func row(_ item: MediaItem) -> some View {
        let added = user.contains(item, in: playlistID)
        return HStack(spacing: 12) {
            ItemArtwork(item: item, cornerRadius: item.isLive ? 22 : 4)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline.weight(.medium)).foregroundStyle(.white).lineLimit(1)
                HStack(spacing: 4) {
                    Image(systemName: item.kind.icon).foregroundStyle(item.kind.color)
                    Text(item.subtitle)
                }
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
            }
            Spacer()
            Button {
                if added {
                    user.remove(item, from: playlistID)
                } else {
                    _ = user.add([item], to: playlistID)
                }
            } label: {
                Image(systemName: added ? "checkmark.circle.fill" : "plus.circle")
                    .font(.title2)
                    .foregroundStyle(added ? Theme.accent : Color.white)
            }
            .buttonStyle(.plain)
        }
    }

    private func runSearch(delay: UInt64) {
        task?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard source == .search || source == .radio else { return }
        guard !q.isEmpty || source == .radio else {
            results = []
            searching = false
            return
        }
        let src = source
        task = Task { @MainActor in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
                if Task.isCancelled { return }
            }
            searching = true
            var found: [MediaItem] = []
            if src == .radio {
                found = (try? await (q.isEmpty ? RadioBrowser.popular() : RadioBrowser.search(q))) ?? []
            } else {
                found = MediaItem.list((try? await YouTubeSearch.search(q)) ?? [])
            }
            if Task.isCancelled { return }
            results = found
            searching = false
        }
    }
}

// MARK: - Añadir desde un enlace

/// Pega un enlace de YouTube, SoundCloud, un MP3 o una emisora y se reproduce o se guarda.
struct AddLinkSheet: View {
    var playlistID: UUID? = nil
    var initialText = ""

    @EnvironmentObject private var user: UserLibrary
    private var player: Player { .shared }
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var item: MediaItem?
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Pega un enlace de YouTube, SoundCloud, un archivo de audio (MP3, M4A…) o una emisora de radio.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                HStack(spacing: 8) {
                    TextField("https://…", text: $text)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.go)
                        .onSubmit { resolve() }
                    PasteButton(payloadType: String.self) { strings in
                        guard let s = strings.first else { return }
                        DispatchQueue.main.async {
                            text = s
                            resolve()
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)
                    .tint(.white)
                }
                .padding(10)
                .panel(cornerRadius: 12)

                if loading {
                    HStack { Spacer(); ProgressView().tint(.white); Spacer() }
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
                if let item {
                    HStack(spacing: 12) {
                        ItemArtwork(item: item, cornerRadius: 6).frame(width: 64, height: 64)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.headline).foregroundStyle(.white).lineLimit(2)
                            HStack(spacing: 4) {
                                Image(systemName: item.kind.icon).foregroundStyle(item.kind.color)
                                Text(item.subtitle)
                            }
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    HStack(spacing: 10) {
                        Button {
                            player.play([item], from: item.kind.label)
                            dismiss()
                        } label: {
                            Label("Reproducir", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        if let playlistID {
                            Button {
                                let added = user.add([item], to: playlistID)
                                AppState.shared.toast(added > 0 ? "Añadida a la playlist" : "Ya estaba en la playlist")
                                dismiss()
                            } label: {
                                Label("Añadir", systemImage: "plus").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(.white)
                        } else {
                            Menu {
                                Button { Prompt.newPlaylist(with: [item]) } label: {
                                    Label("Nueva playlist…", systemImage: "plus")
                                }
                                ForEach(user.playlists) { list in
                                    Button(list.name) {
                                        _ = user.add([item], to: list.id)
                                        AppState.shared.toast("Añadida a «\(list.name)»")
                                    }
                                }
                            } label: {
                                Label("A playlist", systemImage: "text.badge.plus").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(.white)
                        }
                    }
                    Button {
                        user.toggleLike(item)
                    } label: {
                        Label(user.isLiked(item) ? "En Me gusta" : "Añadir a Me gusta",
                              systemImage: user.isLiked(item) ? "heart.fill" : "heart")
                    }
                    .tint(Theme.accent)
                }
                Spacer()
            }
            .padding(16)
            .auroraBackground()
            .navigationTitle("Añadir enlace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Cerrar") { dismiss() } }
            }
            .onAppear {
                if text.isEmpty && !initialText.isEmpty {
                    text = initialText
                    resolve()
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func resolve() {
        let input = text
        guard !input.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        loading = true
        error = nil
        item = nil
        Task { @MainActor in
            do {
                item = try await LinkResolver.resolve(input)
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}

// MARK: - Radio en directo

struct RadioView: View {
    private var player: Player { .shared }
    @EnvironmentObject private var user: UserLibrary
    @State private var query = ""
    @State private var stations: [MediaItem] = []
    @State private var loading = false
    @State private var task: Task<Void, Never>?

    private var favorites: [MediaItem] { user.liked.filter { $0.kind == .radio } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryText)
                    TextField("Busca una emisora (ej. Los 40, jazz, BBC)", text: $query)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                }
                .padding(10)
                .panel(cornerRadius: 12)
                .padding(.bottom, 12)

                if !favorites.isEmpty && query.isEmpty {
                    Text("Tus emisoras").font(.title3.bold()).foregroundStyle(.white).padding(.vertical, 6)
                    ForEach(Array(favorites.enumerated()), id: \.element.id) { i, item in
                        ItemRow(item: item) { player.play(favorites, startAt: i, from: "Tus emisoras") }
                    }
                }
                HStack {
                    Text(query.isEmpty ? "Más escuchadas cerca de ti" : "Resultados")
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                    Spacer()
                    if loading { ProgressView().tint(.white) }
                }
                .padding(.vertical, 6)
                ForEach(Array(stations.enumerated()), id: \.element.id) { i, item in
                    ItemRow(item: item) { player.play(stations, startAt: i, from: "Radio") }
                }
                if stations.isEmpty && !loading {
                    Text("No se encontraron emisoras.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
                Text("Emisoras de radio-browser.info. Toca ♡ en una emisora para tenerla siempre a mano (también en CarPlay).")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.top, 16)
            }
            .padding(16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
        .auroraBackground()
        .navigationTitle("Radio en directo")
        .navigationBarTitleDisplayMode(.inline)
        .withMiniPlayer()
        .onChange(of: query) { _ in load(delay: 450_000_000) }
        .task { if stations.isEmpty { load(delay: 0) } }
    }

    private func load(delay: UInt64) {
        task?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        task = Task { @MainActor in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
                if Task.isCancelled { return }
            }
            loading = true
            let found = (try? await (q.isEmpty ? RadioBrowser.popular() : RadioBrowser.search(q))) ?? []
            if Task.isCancelled { return }
            stations = found
            loading = false
        }
    }
}
