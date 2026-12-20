import SwiftUI
import WebKit

/// Música de YouTube sin anuncios, como en Spotify: buscas, tocas y suena. Después siguen
/// canciones parecidas. Todo con la interfaz de la app; el reproductor de YouTube va por debajo.
struct YouTubeView: View {
    @Binding var showPlayer: Bool
    private let player = YouTubePlayer.shared
    @ObservedObject private var status = PlayingStatus.youtube
    @ObservedObject private var library = YouTubeLibrary.shared
    @State private var query = ""
    @State private var results: [YouTubeSong] = []
    @State private var resultsFor = ""
    @State private var searching = false
    @State private var failed: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var showLog = false
    @ObservedObject private var forYou = ForYou.shared
    @ObservedObject private var dj = DJ.shared
    @State private var showDJ = false
    @ObservedObject private var stats = ListeningStats.shared
    @ObservedObject private var history = SearchHistory.shared
    @ObservedObject private var playlists = PlaylistStore.shared
    @State private var openList: ListRef?
    @State private var addToList: YouTubeSong?
    @State private var coverFlow = false
    @State private var suggestions = YouTubeSearch.Suggestions()
    @State private var suggestionsFor = ""

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Escribiendo algo que aún no se ha buscado: se ven sugerencias.
    private var typing: Bool { !trimmedQuery.isEmpty && trimmedQuery != resultsFor }

    private struct Mood: Hashable {
        let title: String
        let icon: String
    }

    private let moods = [
        Mood(title: "Éxitos del momento", icon: "flame.fill"), Mood(title: "Reggaetón", icon: "speaker.wave.3.fill"),
        Mood(title: "Pop en español", icon: "sparkles"), Mood(title: "Rock clásico", icon: "guitars.fill"),
        Mood(title: "Baladas", icon: "heart.fill"), Mood(title: "Electrónica", icon: "waveform"),
        Mood(title: "Salsa", icon: "music.quarternote.3"), Mood(title: "Lo-fi para concentrarse", icon: "headphones")
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            List {
                if searching {
                    HStack { Spacer(); ProgressView().tint(Theme.secondary); Spacer() }
                        .padding(.vertical, 40).plainRow()
                } else if typing {
                    suggestionsSection
                } else if let failed {
                    failure(failed).plainRow()
                } else if !results.isEmpty {
                    resultsSection
                } else {
                    home
                }
                Color.clear.frame(height: 12).plainRow()
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
        .sheet(isPresented: $showLog) { LogView() }
        .sheet(isPresented: $showDJ) { DJView() }
        .sheet(item: $openList) { PlaylistView(listID: $0.id) }
        .sheet(item: $addToList) { AddToPlaylistView(song: $0) }
        .fullScreenCover(isPresented: $coverFlow) { CoverFlowView(origin: .youtube) }
        .onAppear { forYou.refreshIfStale() }
        .task(id: query) {
            // Sugerencias según escribes (espera a que pares un momento de teclear).
            let q = trimmedQuery
            guard !q.isEmpty, q != resultsFor else { return }
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            if let found = try? await YouTubeSearch.suggestions(q), !Task.isCancelled {
                suggestions = found
                suggestionsFor = q
            }
        }
        .onChange(of: query) { text in
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                searchTask?.cancel()
                results = []
                failed = nil
                searching = false
            }
        }
    }

    // MARK: - Cabecera

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Unlimited").font(.system(size: 34, weight: .bold, design: .rounded))
                Spacer()
                Button { Theme.tap(); coverFlow = true } label: {
                    Image(systemName: "square.stack.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .background(Theme.surfaceStrong, in: Circle())
                }
                .buttonStyle(Pressable())
                .accessibilityLabel("Álbumes en Cover Flow")
                Menu {
                    Text(status.isReady ? "Reproductor listo" : "Preparando el reproductor…")
                    Button { showLog = true } label: { Label("Registro", systemImage: "doc.text") }
                    if !library.recent.isEmpty || !history.searches.isEmpty {
                        Button(role: .destructive) {
                            library.clearRecent()
                            history.clear()
                        } label: {
                            Label("Borrar historial", systemImage: "trash")
                        }
                    }
                    if stats.totalPlays > 0 {
                        Button(role: .destructive) { stats.clear() } label: {
                            Label("Olvidar mis gustos", systemImage: "eraser")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .background(Theme.surfaceStrong, in: Circle())
                }
                .accessibilityLabel("Más opciones")
            }
            HStack(spacing: 8) {
                SearchField(placeholder: "Canciones, artistas, álbumes", text: $query) { runSearch(query) }
                MicButton { text in
                    query = text
                    runSearch(text)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    // MARK: - Resultados

    @ViewBuilder
    private var resultsSection: some View {
        HStack(spacing: 10) {
            PillButton(title: "Reproducir todo", icon: "play.fill", filled: true) {
                player.play(results, startAt: 0)
            }
            PillButton(title: "Aleatorio", icon: "shuffle") {
                player.play(results.shuffled(), startAt: 0)
            }
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 10, trailing: 20))
        .plainRow()

        Text("Resultados para «\(resultsFor)»")
            .font(.footnote).foregroundStyle(Theme.tertiary)
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 4, trailing: 20))
            .plainRow()

        ForEach(results) { song in songRow(song) }
    }

    // MARK: - Inicio (sin búsqueda)

    @ViewBuilder
    private var home: some View {
        if dj.hasTaste || dj.isOn {
            DJCard(dj: dj, status: status) { showDJ = true }
                .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 6, trailing: 20))
                .plainRow()
        }
        forYouSection
        if !history.searches.isEmpty {
            sectionTitle("Búsquedas recientes")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(history.searches, id: \.self) { text in
                        Button { Theme.tap(); query = text; runSearch(text) } label: {
                            Label(text, systemImage: "clock.arrow.circlepath")
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 12).frame(height: 36)
                                .background(Theme.surface, in: Capsule())
                        }
                        .buttonStyle(Pressable())
                        .contextMenu {
                            Button(role: .destructive) { history.remove(text) } label: { Label("Quitar", systemImage: "xmark") }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            .listRowInsets(EdgeInsets())
            .plainRow()
        }
        sectionTitle("Tus listas")
        PlaylistShelf { openList = ListRef(id: $0) }
            .listRowInsets(EdgeInsets())
            .plainRow()
        sectionTitle("Explorar")
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(moods, id: \.title) { mood in
                Button {
                    Theme.tap()
                    query = mood.title
                    runSearch(mood.title)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: mood.icon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 22)
                        Text(mood.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 50)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(Pressable())
            }
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 8, trailing: 20))
        .plainRow()

        if !library.favorites.isEmpty {
            HStack {
                sectionTitleText("Tus favoritas")
                Spacer()
                Button { Theme.tap(); player.play(library.favorites.shuffled(), startAt: 0) } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .background(Theme.surfaceStrong, in: Circle())
                }
                .buttonStyle(Pressable())
                .accessibilityLabel("Favoritas en aleatorio")
            }
            .listRowInsets(EdgeInsets(top: 18, leading: 20, bottom: 6, trailing: 20))
            .plainRow()
            ForEach(library.favorites) { song in songRow(song, list: library.favorites) }
        }

        let top = stats.topSongs
        if !top.isEmpty {
            sectionTitle("Lo que más escuchas")
            SongShelf(songs: top, currentID: status.currentID, onPlay: { player.play(top, startAt: $0) },
                      onAction: shelfAction)
                .listRowInsets(EdgeInsets())
                .plainRow()
            let artists = stats.topArtists
            if !artists.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(artists, id: \.name) { artist in
                            Button { Theme.tap(); query = artist.name; runSearch(artist.name) } label: {
                                Label(artist.name, systemImage: "person.wave.2.fill")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 12).frame(height: 36)
                                    .background(Theme.surface, in: Capsule())
                            }
                            .buttonStyle(Pressable())
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 0, bottom: 0, trailing: 0))
                .plainRow()
            }
        }

        if !library.recent.isEmpty {
            sectionTitle("Escuchado recientemente")
            ForEach(library.recent.prefix(15)) { song in songRow(song) }
        } else if library.favorites.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Theme.accent)
                Text("Busca cualquier canción").font(.headline)
                Text("Suena al momento y sigue con canciones parecidas. También con el móvil bloqueado.")
                    .font(.subheadline).foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
            .padding(.horizontal, 24)
            .plainRow()
        }
    }

    // MARK: - Para ti

    @ViewBuilder
    private var forYouSection: some View {
        if forYou.hasTaste || !forYou.mix.isEmpty {
            HStack {
                sectionTitleText("Para ti")
                Spacer()
                Button {
                    Theme.tap()
                    Task { await forYou.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .background(Theme.surfaceStrong, in: Circle())
                        .rotationEffect(.degrees(forYou.isLoading ? 180 : 0))
                        .animation(forYou.isLoading ? .linear(duration: 0.6).repeatForever(autoreverses: false) : .default,
                                   value: forYou.isLoading)
                }
                .buttonStyle(Pressable())
                .accessibilityLabel("Nuevas sugerencias")
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
            .plainRow()
            ForYouCard(forYou: forYou) { player.play(forYou.mix, startAt: 0) }
                .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 6, trailing: 20))
                .plainRow()
            ForEach(forYou.shelves) { shelf in
                Text(shelf.title)
                    .font(.headline)
                    .lineLimit(1)
                    .listRowInsets(EdgeInsets(top: 14, leading: 20, bottom: 6, trailing: 20))
                    .plainRow()
                SongShelf(songs: shelf.songs, currentID: status.currentID,
                          onPlay: { player.play(shelf.songs, startAt: $0) }, onAction: shelfAction, canHide: true)
                    .listRowInsets(EdgeInsets())
                    .plainRow()
            }
        }
    }

    private func shelfAction(_ action: SongAction, _ song: YouTubeSong) {
        switch action {
        case .playNext: player.playNext(song)
        case .addToQueue: player.addToQueue(song)
        case .favorite: library.toggleFavorite(song)
        case .addToList: addToList = song
        case .hide:
            forYou.hide(song)
            player.announce("No te sugeriré «\(song.title)»")
        }
    }

    // MARK: - Sugerencias

    @ViewBuilder
    private var suggestionsSection: some View {
        let q = trimmedQuery
        let past = Array(history.searches.filter { $0.localizedCaseInsensitiveContains(q) && $0.caseInsensitiveCompare(q) != .orderedSame }.prefix(3))
        // Las sugerencias de una búsqueda anterior se siguen viendo hasta que llegan las nuevas.
        let fresh = suggestionsFor.isEmpty ? YouTubeSearch.Suggestions() : suggestions
        let texts = fresh.texts.filter { text in !past.contains { $0.caseInsensitiveCompare(text) == .orderedSame } && text.caseInsensitiveCompare(q) != .orderedSame }

        suggestionRow(q, icon: "magnifyingglass", bold: true)
        ForEach(past, id: \.self) { suggestionRow($0, icon: "clock.arrow.circlepath") }
        ForEach(Array(texts.prefix(6)), id: \.self) { suggestionRow($0, icon: "magnifyingglass") }
        ForEach(Array(fresh.artists.prefix(2)), id: \.self) { artist in
            Button {
                Theme.tap()
                query = artist
                runSearch(artist)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.fill")
                        .font(.system(size: 16))
                        .frame(width: 40, height: 40)
                        .background(Theme.surfaceStrong, in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(artist).font(.body.weight(.semibold)).lineLimit(1)
                        Text("Artista").font(.caption).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 20))
            .plainRow()
        }
        if !fresh.songs.isEmpty {
            sectionTitle("Canciones")
            ForEach(fresh.songs) { song in songRow(song, list: fresh.songs) }
        }
    }

    /// Una sugerencia: tocarla busca; la flecha la copia al buscador para seguir escribiendo.
    private func suggestionRow(_ text: String, icon: String, bold: Bool = false) -> some View {
        let typed = trimmedQuery
        let label: Text = {
            if bold { return Text("Buscar «\(text)»").fontWeight(.semibold) }
            if text.lowercased().hasPrefix(typed.lowercased()), typed.count < text.count {
                return Text(String(text.prefix(typed.count))).foregroundColor(Theme.secondary)
                    + Text(String(text.dropFirst(typed.count))).fontWeight(.semibold)
            }
            return Text(text)
        }()
        return HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.secondary)
                .frame(width: 22)
            label.lineLimit(1)
            Spacer(minLength: 8)
            if !bold {
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    query = text + " "
                } label: {
                    Image(systemName: "arrow.up.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.tertiary)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Completar con «\(text)»")
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .onTapGesture {
            Theme.tap()
            query = text
            runSearch(text)
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 10))
        .plainRow()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func sectionTitle(_ text: String) -> some View {
        sectionTitleText(text)
            .listRowInsets(EdgeInsets(top: 18, leading: 20, bottom: 6, trailing: 20))
            .plainRow()
    }

    private func sectionTitleText(_ text: String) -> some View {
        Text(text).font(.title3.weight(.bold))
    }

    private func failure(_ text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(Theme.secondary)
            Text(text).font(.subheadline).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
            PillButton(title: "Reintentar", icon: "arrow.clockwise") { runSearch(query) }
                .frame(maxWidth: 200)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: - Fila de canción

    /// Tocar: suena esa canción y después otras parecidas. Con `list`, sigue con esa lista.
    private func songRow(_ song: YouTubeSong, list: [YouTubeSong]? = nil) -> some View {
        let isCurrent = status.currentID == song.id
        return YouTubeRow(song: song, isCurrent: isCurrent, isPlaying: status.isPlaying,
                          isFavorite: library.isFavorite(song)) { action in
            switch action {
            case .playNext: player.playNext(song)
            case .addToQueue: player.addToQueue(song)
            case .favorite: library.toggleFavorite(song)
            case .addToList: addToList = song
            case .hide: forYou.hide(song)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            Theme.tap()
            if isCurrent {
                showPlayer = true
            } else if let list, let position = list.firstIndex(of: song) {
                player.play(list, startAt: position)
            } else {
                player.playSong(song)
            }
        }
        .listRowInsets(EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 8))
        .plainRow()
        .swipeActions(edge: .leading) {
            Button { player.addToQueue(song) } label: { Label("A la cola", systemImage: "text.badge.plus") }
                .tint(Theme.violet)
        }
    }

    // MARK: - Búsqueda

    private func runSearch(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searchTask?.cancel()
        searching = true
        failed = nil
        searchTask = Task {
            do {
                let found = try await YouTubeSearch.search(q)
                guard !Task.isCancelled else { return }
                results = found
                resultsFor = q
                searching = false
                if !found.isEmpty { SearchHistory.shared.add(q) }
                if found.isEmpty { failed = "No hay resultados para «\(q)»." }
                Log.add("Búsqueda «\(q)»: \(found.count) canciones")
            } catch {
                guard !Task.isCancelled else { return }
                searching = false
                resultsFor = q
                failed = error.localizedDescription
                Log.add("Búsqueda «\(q)» falló: \(error.localizedDescription)")
            }
        }
    }
}

enum SongAction { case playNext, addToQueue, favorite, addToList, hide }

struct YouTubeRow: View {
    let song: YouTubeSong
    let isCurrent: Bool
    let isPlaying: Bool
    let isFavorite: Bool
    let onAction: (SongAction) -> Void

    var body: some View {
        HStack(spacing: 12) {
            RemoteArtwork(url: song.thumbnailURL, size: 48, radius: 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if isFavorite {
                        Image(systemName: "heart.fill").font(.system(size: 9)).foregroundStyle(Theme.violet)
                    }
                    Text(song.subtitle).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if isCurrent { Equalizer(playing: isPlaying) }
            Menu {
                Button { onAction(.playNext) } label: { Label("Reproducir a continuación", systemImage: "text.insert") }
                Button { onAction(.addToQueue) } label: { Label("Añadir a la cola", systemImage: "text.badge.plus") }
                Button { onAction(.favorite) } label: {
                    Label(isFavorite ? "Quitar Me gusta" : "Me gusta",
                          systemImage: isFavorite ? "heart.slash" : "heart")
                }
                Button { onAction(.addToList) } label: { Label("Añadir a una lista…", systemImage: "music.note.list") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 34, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Opciones de \(song.title)")
        }
    }
}

/// Coloca el reproductor de YouTube en la ventana (tapado por la app). Tiene que estar en pantalla
/// para que iOS lo trate como un reproductor normal; siempre es el mismo, para que no se corte.
struct YouTubePlayerHost: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { YouTubePlayer.shared.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
    /// Si iOS cierra la ventana de la app (sigue en CarPlay), el reproductor pasa a una propia.
    static func dismantleUIView(_ view: WKWebView, coordinator: ()) {
        DispatchQueue.main.async { YouTubePlayer.shared.ensureHosted() }
    }
}

/// Registro para entender un fallo (se puede copiar y enviar).
struct LogView: View {
    @ObservedObject private var log = Log.shared
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(log.lines.isEmpty ? "Sin entradas todavía." : log.text)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding()
            }
            .background(Theme.background)
            .navigationTitle("Registro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(copied ? "Copiado" : "Copiar") {
                        UIPasteboard.general.string = "Prisma \(Bundle.main.version)\n" + log.text
                        copied = true
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

extension Bundle {
    var version: String {
        let short = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}
