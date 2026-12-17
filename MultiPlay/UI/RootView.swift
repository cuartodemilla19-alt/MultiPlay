import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        TabView(selection: $app.tab) {
            HomeView()
                .tabItem { Label("Inicio", systemImage: "circle.hexagongrid") }
                .tag(AppState.Tab.home)
            SearchView()
                .tabItem { Label("Buscar", systemImage: "magnifyingglass") }
                .tag(AppState.Tab.search)
            LibraryView()
                .tabItem { Label("Biblioteca", systemImage: "square.stack") }
                .tag(AppState.Tab.library)
            YouTubeView()
                .tabItem { Label("YouTube", systemImage: "play.rectangle") }
                .tag(AppState.Tab.youtube)
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) {
            ToastOverlay().padding(.bottom, 128)
        }
        .onAppear {
            // Los reproductores web viven en la ventana desde el inicio
            // para que puedan sonar aunque no se abra su pestaña.
            DispatchQueue.main.async {
                WebViewParking.parkIfNeeded(YouTubeController.shared.webView)
                WebViewParking.parkIfNeeded(SoundCloudPlayer.shared.webView)
                WebViewParking.parkIfNeeded(YouTubeEngine.shared.webView)
                YouTubeEngine.shared.start()   // el reproductor rápido queda listo desde el inicio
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
                ArtworkView(image: info.artwork, placeholder: info.icon, cornerRadius: 9)
                    .frame(width: 42, height: 42)
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Image(systemName: info.icon)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(info.color)
                        Text(info.notice ?? info.subtitle).lineLimit(1)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(info.isError ? Color.orange : Theme.secondaryText)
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
                            ProgressView().tint(Theme.accent)
                        } else {
                            Image(systemName: info.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.black.opacity(0.85))
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(Color.white))
                        }
                    }
                    .frame(width: 42, height: 42)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(info.isPlaying ? "Pausar" : "Reproducir")
                .accessibilityIdentifier("miniPlayPause")
                .accessibilityValue(info.engine == .player && player.isError ? "error"
                                    : info.isPlaying ? "playing"
                                    : (info.engine == .player && player.isBuffering ? "buffering" : "paused"))
            }
            .padding(.leading, 8)
            .padding(.trailing, 6)
            .padding(.vertical, 8)
            progressLine(info)
                .padding(.horizontal, 14)
                .padding(.bottom, 2)
        }
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(colors: [ArtworkPalette.color(for: info.artwork).opacity(0.55),
                                        Theme.background.opacity(0.35)],
                               startPoint: .leading, endPoint: .trailing)
            }
            .environment(\.colorScheme, .dark)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.6))
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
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
            LiveProgressLine(progress: youtube.browserProgress)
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
