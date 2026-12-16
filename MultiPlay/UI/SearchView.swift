import SwiftUI

/// Pestaña Buscar: busca a la vez en tu iPhone y en YouTube Music, sin abrir el navegador.
struct SearchView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var youtube: YouTubeController
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var local: LocalPlayer

    @State private var query = ""
    @State private var results: [YouTubeSong] = []
    @State private var localResults: [Track] = []
    @State private var searchedQuery = ""
    @State private var isSearching = false
    @State private var errorText: String?
    @State private var searchTask: Task<Void, Never>?
    @AppStorage("recentSearches") private var recentSearchesRaw = ""
    @FocusState private var focused: Bool

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var recentSearches: [String] {
        recentSearchesRaw.split(separator: "\n").map(String.init)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Buscar")
                        .font(.largeTitle.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                    searchField
                        .padding(.horizontal, 16)
                    if trimmed.isEmpty {
                        if !recentSearches.isEmpty { recentSearchesSection }
                        browseGrid
                    } else {
                        resultsSection
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Theme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .withMiniPlayer()
            .onChange(of: query) { newValue in scheduleSearch(newValue) }
            .onChange(of: app.pendingSearch) { _ in consumePendingSearch() }
            .onAppear { consumePendingSearch() }
        }
    }

    // MARK: - Campo de búsqueda

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.black)
            TextField("", text: $query, prompt: Text("¿Qué quieres escuchar?").foregroundColor(Color(white: 0.4)))
                .font(.body.weight(.medium))
                .foregroundStyle(Color.black)
                .tint(.black)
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
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color(white: 0.45))
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                Button { query = term } label: {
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
                ForEach(Theme.genres) { genre in
                    Button { query = genre.query } label: {
                        GenreCard(genre: genre).frame(height: 100)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Resultados

    @ViewBuilder
    private var resultsSection: some View {
        if !localResults.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("En tu iPhone").font(.headline).foregroundStyle(.white)
                ForEach(Array(localResults.enumerated()), id: \.element.id) { i, track in
                    TrackRow(track: track,
                             isCurrent: router.active == .local && local.current == track,
                             isPlaying: local.isPlaying) {
                        rememberSearch(trimmed)
                        local.play(queue: localResults, startAt: i, from: "Búsqueda: \(trimmed)")
                    }
                }
            }
            .padding(.horizontal, 16)
        }

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Canciones").font(.headline).foregroundStyle(.white)
                Image(systemName: "play.rectangle.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.color(for: .youtube))
                Spacer()
                if isSearching { ProgressView().tint(.white) }
            }
            if let errorText, results.isEmpty, !isSearching {
                Text(errorText)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.vertical, 12)
            }
            ForEach(Array(results.enumerated()), id: \.element.id) { i, song in
                SongRow(song: song,
                        isCurrent: router.active == .youtube && youtube.current?.id == song.id,
                        isPlaying: youtube.isPlaying) {
                    rememberSearch(searchedQuery)
                    youtube.play(results, startAt: i, from: "Búsqueda: \(searchedQuery)")
                }
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Lógica

    private func consumePendingSearch() {
        guard let pending = app.pendingSearch else { return }
        app.pendingSearch = nil
        query = pending
    }

    /// Búsqueda mientras escribes (espera a que dejes de teclear).
    private func scheduleSearch(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchTask?.cancel()
            results = []
            localResults = []
            errorText = nil
            isSearching = false
            searchedQuery = ""
            return
        }
        runSearch(q, delay: 450_000_000)
    }

    private func runSearch(_ q: String, delay: UInt64) {
        guard !q.isEmpty else { return }
        searchTask?.cancel()
        localResults = matchLocal(q)
        searchTask = Task { @MainActor in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
                if Task.isCancelled { return }
            }
            isSearching = true
            errorText = nil
            do {
                let found = try await YouTubeSearch.search(q)
                if Task.isCancelled { return }
                results = found
                searchedQuery = q
                if found.isEmpty { errorText = "No hay resultados para «\(q)»." }
            } catch {
                if Task.isCancelled { return }
                results = []
                errorText = "No se pudo buscar en YouTube. Revisa tu conexión a internet."
            }
            isSearching = false
        }
    }

    private func matchLocal(_ q: String) -> [Track] {
        guard q.count >= 2 else { return [] }
        let matches = library.allTracks.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.artist.localizedCaseInsensitiveContains(q) ||
            $0.album.localizedCaseInsensitiveContains(q)
        }
        return Array(matches.prefix(5))
    }

    private func rememberSearch(_ q: String) {
        guard !q.isEmpty else { return }
        var list = recentSearches.filter { $0.caseInsensitiveCompare(q) != .orderedSame }
        list.insert(q, at: 0)
        recentSearchesRaw = list.prefix(8).joined(separator: "\n")
    }
}
