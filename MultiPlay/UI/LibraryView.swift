import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: LocalPlayer
    @State private var importing = false
    @State private var search = ""

    private var filtered: [Track] {
        guard !search.isEmpty else { return library.tracks }
        return library.tracks.filter {
            $0.title.localizedCaseInsensitiveContains(search) ||
            $0.artist.localizedCaseInsensitiveContains(search) ||
            $0.album.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if library.tracks.isEmpty && !library.isLoading {
                    VStack(spacing: 8) {
                        Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.secondary)
                        Text("Tu biblioteca está vacía").font(.headline)
                        Text("Pulsa + para importar MP3, M4A, FLAC, WAV… desde Archivos, iCloud Drive o una memoria USB. También puedes copiarlos desde el Finder o iTunes.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .listRowSeparator(.hidden)
                }

                let list = filtered
                ForEach(Array(list.enumerated()), id: \.element.id) { i, track in
                    Button {
                        player.play(queue: list, startAt: i)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .foregroundStyle(player.current == track ? Color.accentColor : .primary)
                                    .lineLimit(1)
                                Text(track.album.isEmpty ? track.artist : "\(track.artist) · \(track.album)")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if player.current == track && player.isPlaying {
                                Image(systemName: "speaker.wave.2.fill").foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    offsets.map { list[$0] }.forEach(library.delete)
                }
            }
            .listStyle(.plain)
            .searchable(text: $search, prompt: "Buscar canciones")
            .refreshable { library.reload() }
            .navigationTitle("Biblioteca")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        let shuffled = library.tracks.shuffled()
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
        }
    }
}
