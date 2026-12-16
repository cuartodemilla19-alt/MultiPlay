import SwiftUI

/// Pantalla completa "Ahora suena": fondo con el color de la carátula, barra de progreso,
/// aleatorio / repetir, Me gusta, salida de audio y cola.
struct NowPlayingView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var local: LocalPlayer
    @EnvironmentObject private var youtube: YouTubeController
    @EnvironmentObject private var spotify: SpotifyController
    @Environment(\.dismiss) private var dismiss
    @State private var showQueue = false

    var body: some View {
        let info = PlaybackInfo.current(router: router, local: local, youtube: youtube, spotify: spotify)
        let playing = info?.isPlaying ?? false

        VStack(spacing: 0) {
            header(info)
            Spacer(minLength: 12)
            ArtworkView(image: info?.artwork,
                        placeholder: info.map { Theme.icon(for: $0.source) } ?? "music.note",
                        cornerRadius: 8)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 360)
                .scaleEffect(playing || info == nil ? 1 : 0.9)
                .shadow(color: .black.opacity(0.45), radius: 24, y: 14)
                .animation(.spring(response: 0.45, dampingFraction: 0.8), value: playing)
            Spacer(minLength: 20)
            titleRow(info)
                .padding(.bottom, 16)
            ScrubBar(elapsed: info?.elapsed ?? 0, duration: info?.duration ?? 0) { router.seek(to: $0) }
                .disabled((info?.duration ?? 0) <= 0)
            noticeLine(info)
            controls(playing: playing, enabled: info != nil)
                .padding(.top, 6)
            footer(info)
                .padding(.top, 22)
        }
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .foregroundStyle(.white)
        .background(
            LinearGradient(colors: [ArtworkPalette.color(for: info?.artwork), Theme.background],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.6), value: info?.title)
        )
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showQueue) {
            QueueSheet()
                .environmentObject(router)
                .environmentObject(local)
                .environmentObject(youtube)
        }
    }

    // MARK: - Partes

    private func header(_ info: PlaybackInfo?) -> some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .frame(width: 40, height: 40)
            }
            Spacer()
            VStack(spacing: 2) {
                Text("REPRODUCIENDO DESDE")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.7))
                Text(info?.context ?? "MultiPlay")
                    .font(.footnote.weight(.bold))
                    .lineLimit(1)
            }
            Spacer()
            Menu {
                if let song = info?.youtubeSong {
                    let liked = youtube.isLiked(song)
                    Button { youtube.toggleLike(song) } label: {
                        Label(liked ? "Quitar de Me gusta" : "Añadir a Me gusta", systemImage: liked ? "heart.slash" : "heart")
                    }
                }
                if info?.source == .youtube {
                    Button { openBrowser() } label: {
                        Label("Ver el vídeo en la pestaña YouTube", systemImage: "play.rectangle")
                    }
                }
                Button { showQueue = true } label: {
                    Label("Cola de reproducción", systemImage: "list.bullet")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.title3.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
    }

    private func titleRow(_ info: PlaybackInfo?) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(info?.title ?? "Nada en reproducción")
                    .font(.title2.bold())
                    .lineLimit(1)
                Text(info?.subtitle ?? "Busca algo para escuchar")
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let song = info?.youtubeSong {
                let liked = youtube.isLiked(song)
                Button { youtube.toggleLike(song) } label: {
                    Image(systemName: liked ? "heart.fill" : "heart")
                        .font(.title2)
                        .foregroundStyle(liked ? Theme.accent : Color.white)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func noticeLine(_ info: PlaybackInfo?) -> some View {
        if let notice = info?.notice {
            HStack(spacing: 6) {
                if info?.isError == true {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else {
                    ProgressView().controlSize(.small).tint(.white)
                }
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        }
    }

    private func controls(playing: Bool, enabled: Bool) -> some View {
        HStack {
            Button { router.shuffle.toggle() } label: {
                Image(systemName: "shuffle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(router.shuffle ? Theme.accent : Color.white)
                    .frame(width: 44, height: 44)
            }
            Spacer()
            Button { router.previous() } label: {
                Image(systemName: "backward.end.fill").font(.system(size: 30))
                    .frame(width: 54, height: 54)
            }
            Spacer()
            Button { router.togglePlayPause() } label: {
                ZStack {
                    Circle().fill(Color.white).frame(width: 70, height: 70)
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.black)
                        .offset(x: playing ? 0 : 3)
                }
            }
            Spacer()
            Button { router.next() } label: {
                Image(systemName: "forward.end.fill").font(.system(size: 30))
                    .frame(width: 54, height: 54)
            }
            Spacer()
            Button { router.cycleRepeat() } label: {
                Image(systemName: router.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(router.repeatMode == .off ? Color.white : Theme.accent)
                    .frame(width: 44, height: 44)
            }
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }

    private func footer(_ info: PlaybackInfo?) -> some View {
        HStack {
            RoutePickerButton().frame(width: 34, height: 34)
            Spacer()
            if info?.source == .youtube {
                Button { openBrowser() } label: {
                    Image(systemName: "play.rectangle").font(.title3)
                }
                .padding(.trailing, 18)
            }
            Button { showQueue = true } label: {
                Image(systemName: "list.bullet").font(.title3)
            }
        }
        .buttonStyle(.plain)
    }

    private func openBrowser() {
        app.tab = .youtube
        dismiss()
    }
}

/// Lista "A continuación".
struct QueueSheet: View {
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var local: LocalPlayer
    @EnvironmentObject private var youtube: YouTubeController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    switch router.active {
                    case .local: localQueue
                    case .youtube: youtubeQueue
                    case .spotify:
                        Text("La cola de Spotify se gestiona en la app de Spotify.")
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Cola")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var localQueue: some View {
        if let current = local.current {
            heading("Sonando ahora")
            TrackRow(track: current, isCurrent: true, isPlaying: local.isPlaying) {}
        }
        if local.index + 1 < local.queue.count {
            heading("A continuación")
            ForEach(Array(local.queue.enumerated()).filter { $0.offset > local.index }, id: \.offset) { item in
                TrackRow(track: item.element, isCurrent: false, isPlaying: false) {
                    local.jump(to: item.offset)
                }
            }
        }
    }

    @ViewBuilder
    private var youtubeQueue: some View {
        if let current = youtube.current {
            heading("Sonando ahora")
            SongRow(song: current, isCurrent: true, isPlaying: youtube.isPlaying) {}
            if youtube.queueIndex + 1 < youtube.queue.count {
                heading("A continuación")
                ForEach(Array(youtube.queue.enumerated()).filter { $0.offset > youtube.queueIndex }, id: \.offset) { item in
                    SongRow(song: item.element, isCurrent: false, isPlaying: false) {
                        youtube.jump(to: item.offset)
                    }
                }
            } else {
                Text("Al terminar, YouTube seguirá con canciones parecidas.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.top, 12)
            }
        } else {
            Text("Estás usando el navegador de YouTube: la cola la gestiona la propia página.")
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.top, 12)
            .padding(.bottom, 4)
    }
}
