import SwiftUI

/// Pestaña Buscar: busca a la vez en tu iPhone, YouTube Music, vídeos de YouTube y radios,
/// con sugerencias mientras escribes y sin abrir el navegador.
struct SearchView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "Todo"
        case songs = "Canciones"
        case videos = "Vídeos"
        case radio = "Radio"
        case iphone = "iPhone"
        var id: String { rawValue }
    }

    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: Player

    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var suggestions: [String] = []
    @State private var songs: [MediaItem] = []
    @State private var videos: [MediaItem] = []
    @State private var radios: [MediaItem] = []
    @State private var searchedQuery = ""
    @State private var isSearching = false
    @State private var errorText: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var suggestTask: Task<Void, Never>?
    @State private var linkText: String?
    @AppStorage("recentSearches") private var recentSearchesRaw = ""
    @FocusState private var focused: Bool

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var recentSearches: [String] {
        recentSearchesRaw.split(separator: "\n").map(String.init)
    }
    private var looksLikeLink: Bool {
        trimmed.hasPrefix("http") || trimmed.contains("youtu.be/") || trimmed.contains("youtube.com/") ||
            trimmed.contains("soundcloud.com/")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ScreenTitle(eyebrow: "YouTube · Radio · iPhone · Enlaces", title: "Buscar")
                        .padding(.horizontal, 16)
                    searchField
                        .padding(.horizontal, 16)
                    if trimmed.isEmpty {
                        if !recentSearches.isEmpty { recentSearchesSection }
                        browseGrid
                    } else if looksLikeLink {
                        linkCard
                    } else {
                        if focused && !suggestions.isEmpty && searchedQuery != trimmed { suggestionsSection }
                        chips
                        resultsSection
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
            .auroraBackground()
            .toolbar(.hidden, for: .navigationBar)
            .withMiniPlayer()
            .navigationDestination(for: LibraryRoute.self) { RouteView(route: $0) }
            .onChange(of: query) { newValue in queryChanged(newValue) }
            .onChange(of: filter) { _ in loadForFilter() }
            .onChange(of: app.pendingSearch) { _ in consumePendingSearch() }
            .onAppear { consumePendingSearch() }
            .sheet(item: Binding(get: { linkText.map { LinkInput(text: $0) } },
                                 set: { linkText = $0?.text })) { input in
                AddLinkSheet(initialText: input.text).appEnvironment()
            }
        }
    }

    private struct LinkInput: Identifiable {
        let text: String
        var id: String { text }
    }

    // MARK: - Campo de búsqueda

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(focused ? Theme.accent : Theme.secondaryText)
            TextField("", text: $query, prompt: Text("Canciones, artistas, radios o un enlace").foregroundColor(Theme.tertiaryText))
                .font(.system(size: 16))
                .foregroundStyle(Color.white)
                .tint(Theme.accent)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit {
                    rememberSearch(trimmed)
                    runSearch(trimmed, delay: 0)
                }
            if !query.isEmpty {
                Button {
                    query = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.tertiaryText)
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(focused ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.hairline),
                          lineWidth: focused ? 1 : 0.6))
        .shadow(color: focused ? Theme.accent.opacity(0.3) : .clear, radius: 12)
        .animation(.easeOut(duration: 0.2), value: focused)
    }

    // MARK: - Sin búsqueda: recientes y géneros

    private var recentSearchesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Búsquedas recientes").font(.headline).foregroundStyle(.white)
                Spacer()
                Button("Borrar") { recentSearchesRaw = "" }
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            ForEach(recentSearches, id: \.self) { term in
                Button { pick(term) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "clock.arrow.circlepath")
                            .foregroundStyle(Theme.secondaryText)
                            .frame(width: 24)
                        Text(term).foregroundStyle(.white)
                        Spacer()
                        Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
    }

    private var browseGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Explorar todo").font(.headline).foregroundStyle(.white)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                NavigationLink(value: LibraryRoute.radio) {
                    GenreCard(genre: Theme.Genre(title: "Radio en directo", query: "",
                                                 color: Color(red: 0.40, green: 0.25, blue: 0.85),
                                                 symbol: "antenna.radiowaves.left.and.right"))
                        .frame(height: 100)
                }
                .buttonStyle(.plain)
                ForEach(Theme.genres) { genre in
                    Button { pick(genre.query) } label: {
                        GenreCard(genre: genre).frame(height: 100)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Enlace pegado

    private var linkCard: some View {
        Button { linkText = trimmed } label: {
            HStack(spacing: 12) {
                Image(systemName: "link")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(width: 50, height: 50)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Abrir enlace").font(.headline).foregroundStyle(.white)
                    Text("Reprodúcelo o guárdalo en una playlist")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.secondaryText)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    // MARK: - Sugerencias y filtros

    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(suggestions, id: \.self) { s in
                Button { pick(s) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(Theme.secondaryText)
                            .frame(width: 24)
                        Text(s).foregroundStyle(.white).lineLimit(1)
                        Spacer()
                        Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Filter.allCases) { f in
                    Chip(title: f.rawValue, selected: filter == f) { filter = f }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Resultados

    @ViewBuilder
    private var resultsSection: some View {
        let local = localMatches(trimmed)
        VStack(alignment: .leading, spacing: 6) {
            switch filter {
            case .all:
                if !local.isEmpty {
                    sectionHeader("En tu iPhone", icon: MediaItem.Kind.local)
                    rows(Array(local.prefix(4)), context: "Búsqueda: \(trimmed)")
                }
                sectionHeader("Canciones", icon: .youtube)
                status(for: songs)
                rows(songs, context: "Búsqueda: \(searchedQuery)")
            case .songs:
                status(for: songs)
                rows(songs, context: "Búsqueda: \(searchedQuery)")
            case .videos:
                status(for: videos)
                rows(videos, context: "Vídeos: \(searchedQuery)")
            case .radio:
                status(for: radios)
                rows(radios, context: "Radio")
            case .iphone:
                if library.deviceAccess != .authorized && library.tracks.isEmpty {
                    AccessCard()
                } else if local.isEmpty {
                    Text("No hay canciones de tu iPhone que coincidan.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
                rows(local, context: "Búsqueda: \(trimmed)")
            }
        }
        .padding(.horizontal, 16)
    }

    private func sectionHeader(_ title: String, icon kind: MediaItem.Kind) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.headline).foregroundStyle(.white)
            Image(systemName: kind.icon).font(.caption).foregroundStyle(kind.color)
            Spacer()
        }
        .padding(.top, 6)
    }

    @ViewBuilder
    private func status(for list: [MediaItem]) -> some View {
        if isSearching && list.isEmpty {
            HStack { Spacer(); ProgressView().tint(.white); Spacer() }
                .padding(.vertical, 12)
        } else if let errorText, list.isEmpty {
            Text(errorText)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .padding(.vertical, 12)
        }
    }

    private func rows(_ items: [MediaItem], context: String) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
            ItemRow(item: item) {
                rememberSearch(searchedQuery.isEmpty ? trimmed : searchedQuery)
                focused = false
                player.play(items, startAt: i, from: context)
            }
        }
    }

    // MARK: - Lógica

    private func consumePendingSearch() {
        guard let pending = app.pendingSearch else { return }
        app.pendingSearch = nil
        filter = .all
        pick(pending)
    }

    private func pick(_ term: String) {
        query = term
        rememberSearch(term)
        runSearch(term, delay: 0)
        focused = false
    }

    private func queryChanged(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchTask?.cancel()
            suggestTask?.cancel()
            songs = []
            videos = []
            radios = []
            suggestions = []
            errorText = nil
            isSearching = false
            searchedQuery = ""
            return
        }
        guard !looksLikeLink else { return }
        if q == searchedQuery { return }
        suggestTask?.cancel()
        suggestTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            if Task.isCancelled { return }
            let list = await YouTubeSearch.suggestions(q)
            if Task.isCancelled { return }
            suggestions = list
        }
        runSearch(q, delay: 500_000_000)
    }

    private func runSearch(_ q: String, delay: UInt64) {
        guard !q.isEmpty, !looksLikeLink else { return }
        searchTask?.cancel()
        let current = filter
        searchTask = Task { @MainActor in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
                if Task.isCancelled { return }
            }
            if searchedQuery != q {
                songs = []
                videos = []
                radios = []
            }
            isSearching = true
            errorText = nil
            await fetch(q, for: current)
            if Task.isCancelled { return }
            searchedQuery = q
            isSearching = false
        }
    }

    /// Al cambiar de filtro se busca lo que falte (vídeos y radios solo cuando se piden).
    private func loadForFilter() {
        let q = trimmed
        guard !q.isEmpty, !looksLikeLink else { return }
        let needs: Bool
        switch filter {
        case .all, .songs: needs = songs.isEmpty || searchedQuery != q
        case .videos: needs = videos.isEmpty || searchedQuery != q
        case .radio: needs = radios.isEmpty || searchedQuery != q
        case .iphone: needs = false
        }
        if needs { runSearch(q, delay: 0) }
    }

    @MainActor
    private func fetch(_ q: String, for filter: Filter) async {
        do {
            switch filter {
            case .all, .songs:
                let found = MediaItem.list(try await YouTubeSearch.search(q))
                if Task.isCancelled { return }
                songs = found
                if found.isEmpty { errorText = "No hay resultados para «\(q)»." }
                // Deja el reproductor de YouTube preparado para que el primer toque suene al instante.
                if let first = found.first, player.current?.kind != .youtube {
                    YouTubeController.shared.prewarm(videoID: first.ref, startAt: 0)
                }
            case .videos:
                let found = MediaItem.list(try await YouTubeSearch.videos(q))
                if Task.isCancelled { return }
                videos = found
                if found.isEmpty { errorText = "No hay vídeos para «\(q)»." }
            case .radio:
                let found = try await RadioBrowser.search(q)
                if Task.isCancelled { return }
                radios = found
                if found.isEmpty { errorText = "No hay emisoras para «\(q)»." }
            case .iphone:
                break
            }
        } catch {
            if Task.isCancelled { return }
            errorText = "No se pudo buscar. Revisa tu conexión a internet."
        }
    }

    private func localMatches(_ q: String) -> [MediaItem] {
        guard q.count >= 2 else { return [] }
        let matches = library.allTracks.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.artist.localizedCaseInsensitiveContains(q) ||
            $0.album.localizedCaseInsensitiveContains(q)
        }
        return MediaItem.list(Array(matches.prefix(filter == .iphone ? 100 : 5)))
    }

    private func rememberSearch(_ q: String) {
        guard !q.isEmpty else { return }
        var list = recentSearches.filter { $0.caseInsensitiveCompare(q) != .orderedSame }
        list.insert(q, at: 0)
        recentSearchesRaw = list.prefix(8).joined(separator: "\n")
    }
}
