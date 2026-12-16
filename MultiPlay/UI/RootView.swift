import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var local: LocalPlayer
    @EnvironmentObject private var youtube: YouTubeController
    @EnvironmentObject private var spotify: SpotifyController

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
        .onAppear {
            // El reproductor de YouTube vive en la ventana desde el inicio
            // para que pueda sonar aunque no se abra su pestaña.
            DispatchQueue.main.async { WebViewParking.parkIfNeeded(youtube.webView) }
        }
        .fullScreenCover(isPresented: $app.showNowPlaying) {
            NowPlayingView()
                .environmentObject(app)
                .environmentObject(router)
                .environmentObject(local)
                .environmentObject(youtube)
                .environmentObject(spotify)
        }
    }
}

extension View {
    /// Mini reproductor encima de la barra de pestañas.
    func withMiniPlayer() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerView() }
    }
}

/// Mini reproductor: carátula, título, salida de audio y play/pausa.
/// El fondo toma el color de la carátula. Al tocarlo se abre "Ahora suena".
struct MiniPlayerView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var local: LocalPlayer
    @EnvironmentObject private var youtube: YouTubeController
    @EnvironmentObject private var spotify: SpotifyController

    var body: some View {
        if let info = PlaybackInfo.current(router: router, local: local, youtube: youtube, spotify: spotify) {
            card(info)
        }
    }

    private func card(_ info: PlaybackInfo) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ArtworkView(image: info.artwork, placeholder: Theme.icon(for: info.source), cornerRadius: 4)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(info.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Image(systemName: Theme.icon(for: info.source))
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Theme.color(for: info.source))
                        Text(info.notice ?? info.subtitle).lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(info.isError ? Color.orange : Color.white.opacity(0.72))
                }
                Spacer(minLength: 6)
                RoutePickerButton().frame(width: 34, height: 34)
                Button { router.togglePlayPause() } label: {
                    Image(systemName: info.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 8)
            .padding(.trailing, 4)
            .padding(.vertical, 7)
            ProgressLine(progress: info.duration > 0 ? info.elapsed / info.duration : 0)
                .padding(.horizontal, 8)
                .padding(.bottom, 1)
        }
        .background(ArtworkPalette.color(for: info.artwork), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
        .contentShape(Rectangle())
        .onTapGesture { app.showNowPlaying = true }
        .animation(.easeInOut(duration: 0.4), value: info.title)
    }
}
