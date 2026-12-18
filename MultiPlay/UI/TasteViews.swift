import SwiftUI

// MARK: - Voz

/// Pantalla de «Escuchando…» para la búsqueda por voz (grande, para leer de un vistazo).
struct VoiceOverlay: View {
    @ObservedObject var voice: VoiceSearch
    @State private var pulse = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.88).ignoresSafeArea()
            VStack(spacing: 26) {
                ZStack {
                    Circle().fill(Theme.accent).opacity(0.25)
                        .frame(width: 190, height: 190)
                        .scaleEffect(pulse ? 1.12 : 0.88)
                    Circle().fill(Theme.accent).frame(width: 120, height: 120)
                    Image(systemName: icon).font(.system(size: 50, weight: .bold)).foregroundStyle(.black)
                }
                .onAppear {
                    withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
                }
                Text(title).font(.system(size: 28, weight: .bold)).multilineTextAlignment(.center)
                Text(detail)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.horizontal, 30)
                if voice.state == .listening {
                    Button { voice.cancel() } label: {
                        Text("Cancelar")
                            .font(.system(size: 20, weight: .semibold))
                            .frame(width: 200, height: 60)
                            .background(Theme.surfaceStrong, in: Capsule())
                    }
                    .buttonStyle(Pressable())
                }
            }
        }
        .transition(.opacity)
        .accessibilityAddTraits(.isModal)
    }

    private var icon: String {
        switch voice.state {
        case .failed: return "exclamationmark"
        case .searching: return "magnifyingglass"
        default: return "mic.fill"
        }
    }

    private var title: String {
        switch voice.state {
        case .listening: return "Te escucho…"
        case .searching: return "Buscando…"
        case .failed: return "No pude escuchar"
        case .idle: return ""
        }
    }

    private var detail: String {
        switch voice.state {
        case .listening: return voice.transcript.isEmpty ? "Di una canción, un artista o un estilo" : "«\(voice.transcript)»"
        case .searching: return "«\(voice.transcript)»"
        case .failed(let message): return message
        case .idle: return ""
        }
    }
}

/// Botón de micrófono para buscar hablando (rellena la búsqueda).
struct MicButton: View {
    @ObservedObject private var voice = VoiceSearch.shared
    let onText: (String) -> Void

    var body: some View {
        Button {
            Theme.tap()
            voice.listen { text in if let text { onText(text) } }
        } label: {
            Image(systemName: voice.isListening ? "waveform" : "mic.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(voice.isListening ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white))
                .frame(width: 38, height: 38)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(Pressable())
        .accessibilityLabel("Buscar con la voz")
    }
}

// MARK: - Para ti

/// Tarjeta grande «Tu mezcla»: canciones nuevas según tus gustos.
struct ForYouCard: View {
    @ObservedObject var forYou: ForYou
    let onPlay: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            collage
            VStack(alignment: .leading, spacing: 4) {
                Text("PARA TI").font(.caption2.weight(.bold)).tracking(1.2).foregroundStyle(Theme.cyan)
                Text("Tu mezcla").font(.title3.weight(.bold))
                Text(subtitle).font(.caption).foregroundStyle(Theme.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            if forYou.isLoading && forYou.mix.isEmpty {
                ProgressView().tint(.white).frame(width: 52, height: 52)
            } else {
                Button { Theme.tap(); onPlay() } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(Theme.accent))
                }
                .buttonStyle(Pressable())
                .accessibilityLabel("Reproducir tu mezcla")
                .disabled(forYou.mix.isEmpty)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Theme.violet.opacity(0.35), Theme.cyan.opacity(0.18)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
    }

    private var subtitle: String {
        if forYou.mix.isEmpty { return forYou.isLoading ? "Preparando sugerencias…" : "Escucha y marca ♥ para recibir sugerencias" }
        var seen = Set<String>()
        let artists = forYou.mix.map(\.artist).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(3)
        return "\(forYou.mix.count) canciones nuevas · " + artists.joined(separator: ", ")
    }

    private var collage: some View {
        let urls = forYou.mix.prefix(4).map(\.thumbnailURL)
        return LazyVGrid(columns: [GridItem(.fixed(31), spacing: 2), GridItem(.fixed(31), spacing: 2)], spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                RemoteArtwork(url: i < urls.count ? urls[i] : nil, size: 31, radius: 4)
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Fila horizontal de canciones (una «estantería» de Para ti o lo más escuchado).
struct SongShelf: View {
    let songs: [YouTubeSong]
    let currentID: String?
    let onPlay: (Int) -> Void
    var onAction: ((SongAction, YouTubeSong) -> Void)?
    var canHide = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                    Button { Theme.tap(); onPlay(i) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            RemoteArtwork(url: song.thumbnailURL, size: 128, radius: 12)
                                .overlay(alignment: .bottomTrailing) {
                                    if song.id == currentID {
                                        Equalizer(playing: true).padding(8)
                                            .background(.ultraThinMaterial, in: Circle()).padding(6)
                                    }
                                }
                            Text(song.title).font(.footnote.weight(.semibold)).lineLimit(1)
                            Text(song.artist).font(.caption2).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                        .frame(width: 128)
                    }
                    .buttonStyle(Pressable())
                    .contextMenu {
                        if let onAction {
                            Button { onAction(.playNext, song) } label: { Label("Reproducir a continuación", systemImage: "text.insert") }
                            Button { onAction(.addToQueue, song) } label: { Label("Añadir a la cola", systemImage: "text.badge.plus") }
                            Button { onAction(.favorite, song) } label: { Label("Me gusta", systemImage: "heart") }
                            Button { onAction(.addToList, song) } label: { Label("Añadir a una lista…", systemImage: "music.note.list") }
                            if canHide {
                                Button(role: .destructive) { onAction(.hide, song) } label: {
                                    Label("No me interesa", systemImage: "hand.thumbsdown")
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }
}

// MARK: - Listas propias

/// Elegir lista (o crear una) para una canción.
struct AddToPlaylistView: View {
    let song: YouTubeSong
    @ObservedObject private var store = PlaylistStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Nueva lista", text: $newName)
                            .submitLabel(.done)
                            .onSubmit(createAndAdd)
                        Button("Crear", action: createAndAdd)
                            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if !store.lists.isEmpty {
                    Section("Tus listas") {
                        ForEach(store.lists) { list in
                            let contains = list.songs.contains { $0.id == song.id }
                            Button {
                                Theme.tap()
                                if store.add(song, to: list.id) {
                                    YouTubePlayer.shared.announce("Añadida a «\(list.name)»")
                                }
                                dismiss()
                            } label: {
                                HStack {
                                    Image(systemName: "music.note.list").foregroundStyle(Theme.cyan)
                                    VStack(alignment: .leading) {
                                        Text(list.name).foregroundStyle(.white)
                                        Text(songCount(list.songs.count)).font(.caption).foregroundStyle(Theme.secondary)
                                    }
                                    Spacer()
                                    if contains { Image(systemName: "checkmark").foregroundStyle(Theme.secondary) }
                                }
                            }
                            .disabled(contains)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Añadir a una lista")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private func createAndAdd() {
        guard !newName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let list = store.create(newName, with: [song])
        YouTubePlayer.shared.announce("Añadida a «\(list.name)»")
        dismiss()
    }
}

func songCount(_ n: Int) -> String { n == 1 ? "1 canción" : "\(n) canciones" }

/// Una lista propia: reproducir, aleatorio, ordenar, quitar, renombrar y borrar.
struct PlaylistView: View {
    let listID: UUID
    @ObservedObject private var store = PlaylistStore.shared
    private let player = YouTubePlayer.shared
    @ObservedObject private var status = PlayingStatus.youtube
    @Environment(\.dismiss) private var dismiss
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Group {
                if let list = store.list(listID) {
                    List {
                        HStack(spacing: 10) {
                            PillButton(title: "Reproducir", icon: "play.fill", filled: true) {
                                player.play(list.songs, startAt: 0, radio: false)
                                dismiss()
                            }
                            PillButton(title: "Aleatorio", icon: "shuffle") {
                                player.play(list.songs.shuffled(), startAt: 0, radio: false)
                                dismiss()
                            }
                        }
                        .disabled(list.songs.isEmpty)
                        .plainRow()
                        if list.songs.isEmpty {
                            Text("Añade canciones desde el menú ⋯ de cualquier canción o desde el reproductor.")
                                .font(.subheadline).foregroundStyle(Theme.secondary)
                                .plainRow()
                        }
                        ForEach(Array(list.songs.enumerated()), id: \.element.id) { i, song in
                            HStack(spacing: 12) {
                                RemoteArtwork(url: song.thumbnailURL, size: 44, radius: 6)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(song.title).lineLimit(1)
                                        .foregroundStyle(status.currentID == song.id ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white))
                                    Text(song.subtitle).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                Theme.tap()
                                player.play(list.songs, startAt: i, radio: false)
                            }
                            .plainRow()
                        }
                        .onDelete { store.remove(at: $0, from: listID) }
                        .onMove { store.move(from: $0, to: $1, in: listID) }
                    }
                    .listStyle(.plain)
                    .navigationTitle(list.name)
                } else {
                    Text("Esta lista ya no existe.").foregroundStyle(Theme.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        EditButton()
                        Button { newName = store.list(listID)?.name ?? ""; renaming = true } label: {
                            Label("Renombrar", systemImage: "pencil")
                        }
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Label("Borrar lista", systemImage: "trash")
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .alert("Renombrar lista", isPresented: $renaming) {
                TextField("Nombre", text: $newName)
                Button("Guardar") { store.rename(listID, to: newName) }
                Button("Cancelar", role: .cancel) {}
            }
            .confirmationDialog("¿Borrar esta lista?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Borrar lista", role: .destructive) { store.delete(listID); dismiss() }
            } message: {
                Text("Las canciones siguen en Unlimited; solo se borra la lista.")
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// Fila horizontal con tus listas (y botón para crear una).
struct PlaylistShelf: View {
    @ObservedObject private var store = PlaylistStore.shared
    let onOpen: (UUID) -> Void
    @State private var creating = false
    @State private var name = ""

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                Button { creating = true } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "plus").font(.system(size: 28, weight: .semibold)).foregroundStyle(Theme.accent)
                            .frame(width: 110, height: 110)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        Text("Nueva lista").font(.footnote.weight(.semibold))
                    }
                }
                .buttonStyle(Pressable())
                ForEach(store.lists) { list in
                    Button { Theme.tap(); onOpen(list.id) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            ZStack {
                                if let first = list.songs.first {
                                    RemoteArtwork(url: first.thumbnailURL, size: 110, radius: 14)
                                } else {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surfaceStrong)
                                        .frame(width: 110, height: 110)
                                        .overlay(Image(systemName: "music.note.list").font(.title).foregroundStyle(Theme.secondary))
                                }
                            }
                            Text(list.name).font(.footnote.weight(.semibold)).lineLimit(1)
                            Text(songCount(list.songs.count)).font(.caption2).foregroundStyle(Theme.secondary)
                        }
                        .frame(width: 110)
                    }
                    .buttonStyle(Pressable())
                }
            }
            .padding(.horizontal, 20)
        }
        .alert("Nueva lista", isPresented: $creating) {
            TextField("Nombre", text: $name)
            Button("Crear") {
                let list = PlaylistStore.shared.create(name)
                name = ""
                onOpen(list.id)
            }
            Button("Cancelar", role: .cancel) { name = "" }
        }
    }
}

/// Para abrir una lista en una hoja.
struct ListRef: Identifiable { let id: UUID }
