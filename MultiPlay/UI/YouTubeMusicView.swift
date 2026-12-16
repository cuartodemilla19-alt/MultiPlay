import SwiftUI

/// Pestaña YouTube en modo "Música": como un reproductor, sin la web.
/// Buscador, géneros, lo último escuchado y una lista que se reproduce con un toque.
/// La web completa sigue a un toque (modo "Explorar").
struct YouTubeMusicView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var user: UserLibrary
    @ObservedObject private var yt = YouTubeController.shared
    @AppStorage("youtubeTabExplore") private var explore = false
    @State private var query = ""
    @State private var results: [MediaItem] = []
    @State private var listTitle = ""
    @State private var selectedGenre: String?
    @State private var loading = false
    @State private var errorText: String?
    @State private var task: Task<Void, Never>?
    @FocusState private var focused: Bool

    /// (Botón, búsqueda)
    static let genres: [(String, String)] = [
        ("Éxitos", "éxitos del momento"), ("Pop", "pop éxitos"), ("Reguetón", "reggaeton éxitos"),
        ("Rock", "rock clásico"), ("Electrónica", "música electrónica"), ("Baladas", "baladas en español"),
        ("Relax", "música relajante"), ("Entrenar", "música para entrenar"), ("Rap", "rap éxitos")
    ]
    /// Lo ya buscado en esta sesión: volver a un género es instantáneo y no gasta datos.
    private static var cache: [String: [MediaItem]] = [:]

    private var history: [MediaItem] { user.youtubeHistory(limit: 15) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if yt.needsSignIn { signInBanner }
                searchField
                genreChips
                if query.isEmpty && !history.isEmpty { historyRow }
                resultsSection
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
        .task {
            if results.isEmpty, let first = Self.genres.first { pickGenre(first) }
        }
    }

    // MARK: - YouTube pide cuenta

    private var signInBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("YouTube pide iniciar sesión", systemImage: "person.crop.circle.badge.exclamationmark")
                .font(.headline)
                .foregroundStyle(.white)
            Text("Para confirmar que no eres un robot, YouTube no deja reproducir sin cuenta. Entra una vez con tu cuenta de Google y queda guardado.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
            Button {
                explore = true
                yt.openSignIn()
            } label: {
                Text("Iniciar sesión")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.black.opacity(0.85))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Theme.gradient))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("youtubeSignIn")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.accent.opacity(0.5), lineWidth: 0.8))
        .padding(.horizontal, 16)
    }

    // MARK: - Buscador

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryText)
            TextField("Canciones o artistas en YouTube", text: $query)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { search(query, title: "Resultados") }
                .accessibilityIdentifier("youtubeMusicSearch")
            if !query.isEmpty {
                Button {
                    query = ""
                    if let genre = Self.genres.first(where: { $0.0 == selectedGenre }) ?? Self.genres.first {
                        pickGenre(genre)
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Borrar búsqueda")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.6))
        .padding(.horizontal, 16)
    }

    private var genreChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.genres, id: \.0) { genre in
                    Chip(title: genre.0, selected: query.isEmpty && selectedGenre == genre.0) {
                        query = ""
                        focused = false
                        pickGenre(genre)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Lo último escuchado

    private var historyRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Escuchado hace poco")
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(history.enumerated()), id: \.element.id) { i, item in
                        Button {
                            player.play(history, startAt: i, from: "Escuchado en YouTube")
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ItemArtwork(item: item, cornerRadius: 10)
                                    .frame(width: 118, height: 118)
                                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Theme.hairline, lineWidth: 0.6))
                                Text(item.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .frame(width: 118, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    // MARK: - Lista

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Text(listTitle)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer()
                if !results.isEmpty {
                    roundButton("shuffle", label: "Aleatorio") {
                        player.play(results, from: listTitle, shuffled: true)
                    }
                    roundButton("play.fill", label: "Reproducir", prominent: true) {
                        player.play(results, from: listTitle, shuffled: false)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 4)

            if loading && results.isEmpty {
                HStack { Spacer(); ProgressView().tint(.white); Spacer() }.padding(.vertical, 24)
            } else if let errorText, results.isEmpty {
                VStack(spacing: 10) {
                    Text(errorText)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                    Button("Reintentar") { search(lastQuery, title: listTitle, force: true) }
                        .buttonStyle(.bordered)
                        .tint(Theme.accent)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            }
            ForEach(Array(results.enumerated()), id: \.element.id) { i, item in
                ItemRow(item: item) {
                    focused = false
                    player.play(results, startAt: i, from: listTitle)
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func roundButton(_ symbol: String, label: String, prominent: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: prominent ? 17 : 15, weight: .bold))
                .foregroundStyle(prominent ? Color.black.opacity(0.85) : .white)
                .frame(width: prominent ? 46 : 38, height: prominent ? 46 : 38)
                .background {
                    if prominent {
                        Circle().fill(Theme.gradient).shadow(color: Theme.accent.opacity(0.5), radius: 10)
                    } else {
                        Circle().fill(Theme.surface)
                    }
                }
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: prominent ? 0 : 0.6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - Búsqueda

    @State private var lastQuery = ""

    private func pickGenre(_ genre: (String, String)) {
        selectedGenre = genre.0
        search(genre.1, title: genre.0)
    }

    private func search(_ text: String, title: String, force: Bool = false) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        lastQuery = q
        listTitle = q == text && title == "Resultados" ? "«\(q)»" : title
        errorText = nil
        task?.cancel()
        if !force, let cached = Self.cache[q] {
            results = cached
            return
        }
        results = []
        loading = true
        task = Task { @MainActor in
            defer { if !Task.isCancelled { loading = false } }
            do {
                let found = MediaItem.list(try await YouTubeSearch.search(q))
                if Task.isCancelled { return }
                results = found
                if found.isEmpty {
                    errorText = "No hay resultados para «\(q)»."
                } else {
                    Self.cache[q] = found
                    // Deja preparada la primera para que el primer toque suene al instante.
                    if let first = found.first, player.current?.kind != .youtube {
                        YouTubeController.shared.prewarm(videoID: first.ref, startAt: 0)
                    }
                }
            } catch {
                if Task.isCancelled { return }
                errorText = "No se pudo buscar en YouTube. Comprueba la conexión."
            }
        }
    }
}
