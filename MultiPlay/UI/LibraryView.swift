import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: LocalPlayer
    @State private var importing = false
    @State private var search = ""

    private func filter(_ list: [Track]) -> [Track] {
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
                deviceSection
                importedSection
            }
            .listStyle(.insetGrouped)
            .searchable(text: $search, prompt: "Buscar canciones")
            .refreshable { library.reload() }
            .navigationTitle("Biblioteca")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        let shuffled = library.allTracks.shuffled()
                        if !shuffled.isEmpty { player.play(queue: shuffled, startAt: 0) }
                    } label: { Image(systemName: "shuffle") }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { importing = true } label: { Image(systemName: "plus") }
                }
            }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [.audio],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { library.importFiles(urls) }
            }
            .safeAreaInset(edge: .bottom) { MiniPlayerView() }
            .task {
                if library.deviceAccess == .notDetermined { library.requestDeviceAccess() }
            }
        }
    }

    // MARK: - Música del iPhone (app Música)

    @ViewBuilder
    private var deviceSection: some View {
        switch library.deviceAccess {
        case .authorized:
            let list = filter(library.deviceTracks)
            Section("Música del iPhone (\(library.deviceTracks.count))") {
                if library.deviceTracks.isEmpty {
                    Text("No hay canciones en la app Música de este iPhone.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(Array(list.enumerated()), id: \.element.id) { i, track in
                    row(track) { player.play(queue: list, startAt: i) }
                }
            }
        case .notDetermined:
            Section("Música del iPhone") {
                Button {
                    library.requestDeviceAccess()
                } label: {
                    Label("Permitir acceso a la música del iPhone", systemImage: "music.note.house")
                }
            }
        default:
            Section("Música del iPhone") {
                Text("MultiPlay no tiene permiso para leer la app Música. Actívalo en Ajustes → MultiPlay → Contenido multimedia y Apple Music.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Abrir Ajustes") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            }
        }
    }

    // MARK: - Importadas

    @ViewBuilder
    private var importedSection: some View {
        let list = filter(library.tracks)
        Section("Importadas (\(library.tracks.count))") {
            if library.tracks.isEmpty && !library.isLoading {
                Text("Pulsa + para importar MP3, M4A, FLAC, WAV… desde Archivos, iCloud Drive o una memoria USB.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { i, track in
                row(track) { player.play(queue: list, startAt: i) }
            }
            .onDelete { offsets in
                offsets.map { list[$0] }.forEach(library.delete)
            }
        }
    }

    // MARK: - Fila

    private func row(_ track: Track, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .foregroundStyle(player.current == track ? Color.accentColor : .primary)
                        .lineLimit(1)
                    Text(track.album.isEmpty ? track.artist : "\(track.artist) · \(track.album)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if track.isProtected {
                    Image(systemName: "applelogo").font(.caption2).foregroundStyle(.secondary)
                }
                if player.current == track && player.isPlaying {
                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(Color.accentColor)
                }
            }
        }
    }
}
