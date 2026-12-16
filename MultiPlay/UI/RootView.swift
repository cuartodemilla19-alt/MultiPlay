import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var youtube: YouTubeController

    var body: some View {
        TabView(selection: $app.tab) {
            HomeView()
                .tabItem { Label("Inicio", systemImage: "house.fill") }
                .tag(AppState.Tab.home)
            SearchView()
                .tabItem { Label("Buscar", systemImage: "magnifyingglass") }
                .tag(AppState.Tab.search)
            LibraryView()
                .tabItem { Label("Tu biblioteca", systemImage: "books.vertical.fill") }
                .tag(AppState.Tab.library)
            YouTubeView()
                .tabItem { Label("YouTube", systemImage: "play.rectangle.fill") }
                .tag(AppState.Tab.youtube)
        }
        .tint(.white)
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) {
            ToastOverlay().padding(.bottom, 128)
        }
        .onAppear {
            // Los reproductores web viven en la ventana desde el inicio
            // para que puedan sonar aunque no se abra su pestaña.
            DispatchQueue.main.async {
                WebViewParking.parkIfNeeded(youtube.webView)
                WebViewParking.parkIfNeeded(SoundCloudPlayer.shared.webView)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                Player.shared.warmUpAfterLaunch()
            }
        }
        .fullScreenCover(isPresented: $app.showNowPlaying) {
            NowPlayingView().appEnvironment()
        }
    }
}

extension View {
    /// Mini reproductor encima de la barra de pestañas.
    func withMiniPlayer() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerView() }
    }

    /// Todos los objetos compartidos (para hojas y pantallas presentadas).
    func appEnvironment() -> some View {
        self.environmentObject(AppState.shared)
            .environmentObject(AudioRouter.shared)
            .environmentObject(LibraryStore.shared)
            .environmentObject(UserLibrary.shared)
            .environmentObject(Player.shared)
            .environmentObject(AudioEffects.shared)
            .environmentObject(YouTubeController.shared)
            .environmentObject(SpotifyController.shared)
    }
}

/// Mini reproductor: carátula, título, salida de audio, Me gusta y play/pausa.
/// El fondo toma el color de la carátula. Tócalo para abrir "Ahora suena";
/// desliza a los lados para cambiar de canción.
struct MiniPlayerView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: UserLibrary
    @EnvironmentObject private var youtube: YouTubeController
    @EnvironmentObject private var spotify: SpotifyController
    @State private var dragX: CGFloat = 0

    var body: some View {
        if let info = PlaybackInfo.current(router: router, player: player, youtube: youtube, spotify: spotify) {
            card(info)
        }
    }

    private func card(_ info: PlaybackInfo) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ArtworkView(image: info.artwork, placeholder: info.icon, cornerRadius: 4)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(info.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Image(systemName: info.icon)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(info.color)
                        Text(info.notice ?? info.subtitle).lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(info.isError ? Color.orange : Color.white.opacity(0.72))
                }
                .offset(x: dragX)
                Spacer(minLength: 6)
                RoutePickerButton().frame(width: 32, height: 32)
                if info.engine == .player, let item = info.item {
                    let liked = library.isLiked(item)
                    Button { library.toggleLike(item) } label: {
                        Image(systemName: liked ? "heart.fill" : "heart")
                            .font(.title3)
                            .foregroundStyle(liked ? Theme.accent : Color.white)
                            .frame(width: 34, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Button { router.togglePlayPause() } label: {
                    Group {
                        if info.engine == .player && player.isBuffering && !player.isPlaying && !player.isError {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: info.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title3)
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 8)
            .padding(.trailing, 4)
            .padding(.vertical, 7)
            progressLine(info)
                .padding(.horizontal, 8)
                .padding(.bottom, 1)
        }
        .background(ArtworkPalette.color(for: info.artwork), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
        .contentShape(Rectangle())
        .onTapGesture { app.showNowPlaying = true }
        .gesture(
            DragGesture(minimumDistance: 25)
                .onChanged { g in
                    if abs(g.translation.width) > abs(g.translation.height) { dragX = g.translation.width * 0.4 }
                }
                .onEnded { g in
                    if g.translation.width < -70 { router.next() } else if g.translation.width > 70 { router.previous() }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { dragX = 0 }
                }
        )
        .animation(.easeInOut(duration: 0.4), value: info.title)
    }

    @ViewBuilder
    private func progressLine(_ info: PlaybackInfo) -> some View {
        switch info.engine {
        case .player:
            if info.isLive {
                ProgressLine(progress: 1, color: info.color.opacity(0.8))
            } else {
                LiveProgressLine(progress: player.progress)
            }
        case .browser:
            ProgressLine(progress: youtube.duration > 0 ? youtube.currentTime / youtube.duration : 0)
        case .spotify:
            ProgressLine(progress: 0)
        }
    }
}

/// Línea de progreso que se redibuja sola (sin redibujar el resto de la interfaz).
struct LiveProgressLine: View {
    @ObservedObject var progress: PlaybackProgress

    var body: some View {
        ProgressLine(progress: progress.duration > 0 ? progress.elapsed / progress.duration : 0)
    }
}
