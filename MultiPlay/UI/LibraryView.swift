import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    enum Origin: Hashable { case device, imported }

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: LocalPlayer
    @State private var origin: Origin = .device
    @State private var importing = false
    @State private var search = ""

    private var filtered: [Track] {
        let list = origin == .device ? library.deviceTracks : library.tracks
        guard !search.isEmpty else { return list }
        return list.filter {
            $0.title.localizedCaseInsensitiveContains(search) ||
            $0.artist.localizedCaseInsensitiveContains(search) ||
            $0.album.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                header
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                content
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .searchable(text: $search, prompt: "Buscar canciones, artistas o álbumes")
            .refreshable { library.reload() }
            .navigationTitle("Biblioteca")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { importing = true } label: {
                        Image(systemName: "plus.circle.fill").font(.title3)
                    }
                }
            }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [.audio],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    library.importFiles(urls)
                    origin = .imported
                }
            }
            .safeAreaInset(edge: .bottom) { MiniPlayerView() }
            .task {
                if library.deviceAccess == .notDetermined { library.requestDeviceAccess() }
            }
        }
    }

    // MARK: - Cabecera

    private var header: some View {
        VStack(spacing: 14) {
            Picker("Origen", selection: $origin) {
                Text("Música del iPhone").tag(Origin.device)
                Text("Importadas").tag(Origin.imported)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 12) {
                Button { play(shuffled: false) } label: {
                    Label("Reproducir", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(.white)
                }
                Button { play(shuffled: true) } label: {
                    Label("Aleatorio", systemImage: "shuffle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(Theme.cyan)
                }
            }
            .buttonStyle(.plain)
            .disabled(filtered.isEmpty)
            .opacity(filtered.isEmpty ? 0.45 : 1)
        }
    }

    private func play(shuffled: Bool) {
        let list = shuffled ? filtered.shuffled() : filtered
        guard !list.isEmpty else { return }
        player.play(queue: list, startAt: 0)
    }

    // MARK: - Contenido

    @ViewBuilder
    private var content: some View {
        if origin == .device && library.deviceAccess != .authorized {
            accessCard
        } else {
            let list = filtered
            let deleteAction: ((IndexSet) -> Void)? = origin == .imported
                ? { offsets in offsets.map { list[$0] }.forEach(library.delete) }
                : nil
            if list.isEmpty {
                emptyState
            } else {
                Section {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, track in
                        Button { player.play(queue: list, startAt: i) } label: {
                            TrackRow(track: track,
                                     isCurrent: player.current == track,
                                     isPlaying: player.isPlaying)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(Color.white.opacity(0.06))
                    }
                    .onDelete(perform: deleteAction)
                } header: {
                    Text("\(list.count) canciones")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var accessCard: some View {
        let undecided = library.deviceAccess == .notDetermined
        return VStack(spacing: 14) {
            Image(systemName: "music.note.house.fill")
                .font(.system(size: 46))
                .foregroundStyle(Theme.gradient)
            Text("Tu música del iPhone").font(.headline)
            Text(undecided
                 ? "Permite el acceso para ver las canciones de la app Música."
                 : "Activa el acceso en Ajustes → MultiPlay → Contenido multimedia y Apple Music.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(undecided ? "Permitir acceso" : "Abrir Ajustes") {
                if undecided {
                    library.requestDeviceAccess()
                } else if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: origin == .device ? "music.note.list" : "square.and.arrow.down.on.square")
                .font(.system(size: 42))
                .foregroundStyle(Theme.gradient)
            Text(search.isEmpty ? "No hay canciones" : "Sin resultados").font(.headline)
            if search.isEmpty {
                Text(origin == .device
                     ? "Las canciones deben estar en la biblioteca de la app Música (sincronizadas, compradas o añadidas de Apple Music)."
                     : "Pulsa + para importar MP3, M4A, FLAC, WAV… desde Archivos, iCloud Drive o una memoria USB.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}
