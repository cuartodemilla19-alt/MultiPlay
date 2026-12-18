import MediaPlayer
import SwiftUI
import UniformTypeIdentifiers

struct MusicView: View {
    @Binding var showPlayer: Bool
    @ObservedObject private var library = LocalLibrary.shared
    private let player = LocalPlayer.shared
    @ObservedObject private var status = PlayingStatus.local
    @ObservedObject private var likes = LocalLikes.shared
    @State private var query = ""
    @State private var onlyLiked = false
    @State private var importing = false
    @State private var coverFlow = false

    private var songs: [Song] {
        let all = onlyLiked ? library.songs.filter { likes.ids.contains($0.id) } : library.songs
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        let list = songs
        List {
            header(count: list.count)
                .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
                .plainRow()

            if library.deviceAccess == .notDetermined {
                deviceCard.plainRow()
                    .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 8, trailing: 20))
            }

            if library.songs.isEmpty && !library.isLoading {
                emptyState.plainRow()
            }

            ForEach(Array(list.enumerated()), id: \.element.id) { position, song in
                SongRow(song: song, isCurrent: status.currentID == song.id, isPlaying: status.isPlaying,
                        isLiked: likes.ids.contains(song.id))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard song.isPlayable else { return }
                        Theme.tap()
                        if status.currentID == song.id { showPlayer = true } else { player.play(list, startAt: position) }
                    }
                    .listRowInsets(EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 16))
                    .plainRow()
                    .swipeActions(edge: .leading) {
                        let liked = likes.ids.contains(song.id)
                        Button { Theme.tap(); likes.toggle(song) } label: {
                            Label(liked ? "Quitar" : "Me gusta", systemImage: liked ? "heart.slash" : "heart.fill")
                        }
                        .tint(Theme.violet)
                    }
                    .contextMenu {
                        let liked = likes.ids.contains(song.id)
                        Button { likes.toggle(song) } label: {
                            Label(liked ? "Quitar Me gusta" : "Me gusta", systemImage: liked ? "heart.slash" : "heart")
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        if song.isImported {
                            Button(role: .destructive) { library.delete(song) } label: { Label("Borrar", systemImage: "trash") }
                        }
                    }
            }

            Color.clear.frame(height: 12).plainRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await withCheckedContinuation { c in library.reload { c.resume() } } }
        .fullScreenCover(isPresented: $coverFlow) { CoverFlowView(origin: .local) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { library.importFiles(urls) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            library.reload()   // por si se copiaron canciones desde el ordenador o la app Archivos
        }
    }

    private func header(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Música").font(.system(size: 34, weight: .bold, design: .rounded))
                Spacer()
                if library.isLoading { ProgressView().tint(Theme.secondary) }
                if !library.songs.isEmpty {
                    Button { Theme.tap(); coverFlow = true } label: {
                        Image(systemName: "square.stack.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(Theme.surfaceStrong, in: Circle())
                    }
                    .buttonStyle(Pressable())
                    .accessibilityLabel("Álbumes en Cover Flow")
                }
                Button { importing = true } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .background(Theme.surfaceStrong, in: Circle())
                }
                .buttonStyle(Pressable())
                .accessibilityLabel("Importar canciones")
            }
            if !library.songs.isEmpty {
                SearchField(placeholder: "Buscar en tu música", text: $query)
                HStack(spacing: 10) {
                    PillButton(title: "Reproducir", icon: "play.fill", filled: true) {
                        player.play(songs, startAt: 0)
                    }
                    PillButton(title: "Aleatorio", icon: "shuffle") {
                        player.play(songs, startAt: Int.random(in: 0..<max(songs.count, 1)), shuffled: true)
                    }
                }
                HStack {
                    Text(count == 1 ? "1 canción" : "\(count) canciones")
                        .font(.footnote).foregroundStyle(Theme.tertiary)
                    Spacer()
                    if !likes.ids.isEmpty || onlyLiked {
                        Button {
                            Theme.tap()
                            withAnimation(.easeOut(duration: 0.15)) { onlyLiked.toggle() }
                        } label: {
                            Label("Me gusta", systemImage: onlyLiked ? "heart.fill" : "heart")
                                .font(.footnote.weight(.semibold))
                                .padding(.horizontal, 12).frame(height: 30)
                                .foregroundStyle(onlyLiked ? Color.black : Color.white)
                                .background {
                                    if onlyLiked { Capsule().fill(Theme.accent) } else { Capsule().fill(Theme.surfaceStrong) }
                                }
                        }
                        .buttonStyle(Pressable())
                        .accessibilityLabel(onlyLiked ? "Ver todas" : "Ver solo Me gusta")
                    }
                }
            }
        }
    }

    private var deviceCard: some View {
        Button { library.requestDeviceAccess() } label: {
            HStack(spacing: 12) {
                Image(systemName: "iphone").font(.title3).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Añadir la música del iPhone").font(.subheadline.weight(.semibold))
                    Text("Las canciones de la app Música").font(.caption).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.tertiary)
            }
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(Pressable())
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(Theme.accent)
            Text("Aún no hay canciones").font(.headline)
            Text("Importa archivos de audio desde la app Archivos o cópialos al iPhone desde el ordenador (carpeta de Prisma).")
                .font(.subheadline).foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
            PillButton(title: "Importar canciones", icon: "plus", filled: true) { importing = true }
                .frame(maxWidth: 260)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
        .padding(.horizontal, 30)
    }
}

struct SongRow: View {
    let song: Song
    let isCurrent: Bool
    let isPlaying: Bool
    var isLiked = false

    var body: some View {
        HStack(spacing: 12) {
            Artwork(song: song, size: 48, radius: 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if isLiked {
                        Image(systemName: "heart.fill").font(.system(size: 9)).foregroundStyle(Theme.violet)
                    }
                    Text(song.isPlayable ? song.artist : "\(song.artist) · protegida por Apple Music")
                        .font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if isCurrent {
                Equalizer(playing: isPlaying)
            } else if song.duration > 0 {
                Text(Theme.time(song.duration)).font(.caption.monospacedDigit()).foregroundStyle(Theme.tertiary)
            }
        }
        .opacity(song.isPlayable ? 1 : 0.4)
    }
}

extension View {
    /// Fila de lista sin fondo ni separador.
    func plainRow() -> some View {
        listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}
