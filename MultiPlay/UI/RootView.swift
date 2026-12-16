import SwiftUI

struct RootView: View {
    @EnvironmentObject private var youtube: YouTubeController

    var body: some View {
        TabView {
            LibraryView()
                .tabItem { Label("Biblioteca", systemImage: "music.note.list") }
            YouTubeView()
                .tabItem { Label("YouTube", systemImage: "play.rectangle.fill") }
            SpotifyView()
                .tabItem { Label("Spotify", systemImage: "dot.radiowaves.left.and.right") }
        }
        .tint(Theme.cyan)
        .onAppear {
            // El navegador de YouTube se mantiene en la ventana desde el inicio
            // para que pueda sonar aunque no se abra su pestaña.
            DispatchQueue.main.async { WebViewParking.parkIfNeeded(youtube.webView) }
        }
    }
}

/// Mini reproductor flotante: muestra la fuente activa y abre "Ahora suena" al tocarlo.
struct MiniPlayerView: View {
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var local: LocalPlayer
    @EnvironmentObject private var youtube: YouTubeController
    @EnvironmentObject private var spotify: SpotifyController
    @State private var showFull = false

    var body: some View {
        VStack(spacing: 0) {
            if let info = PlaybackInfo.current(router: router, local: local, youtube: youtube, spotify: spotify) {
                card(info)
            }
        }
        .fullScreenCover(isPresented: $showFull) {
            NowPlayingView()
                .environmentObject(router)
                .environmentObject(local)
                .environmentObject(youtube)
                .environmentObject(spotify)
        }
    }

    private func card(_ info: PlaybackInfo) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ArtworkView(image: info.artwork, placeholder: Theme.icon(for: info.source), cornerRadius: 10)
                    .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(Theme.color(for: info.source)).frame(width: 6, height: 6)
                        Text(info.subtitle).lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button { router.togglePlayPause() } label: {
                    Image(systemName: info.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .frame(width: 40, height: 40)
                }
                Button { router.next() } label: {
                    Image(systemName: "forward.fill")
                        .font(.title3)
                        .frame(width: 36, height: 40)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            ProgressLine(progress: info.duration > 0 ? info.elapsed / info.duration : 0,
                         color: Theme.color(for: info.source))
        }
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .onTapGesture { showFull = true }
    }
}
