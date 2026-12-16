import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            LibraryView()
                .tabItem { Label("Biblioteca", systemImage: "music.note.list") }
            YouTubeView()
                .tabItem { Label("YouTube", systemImage: "play.rectangle.fill") }
            SpotifyView()
                .tabItem { Label("Spotify", systemImage: "dot.radiowaves.left.and.right") }
        }
    }
}

/// Mini reproductor que muestra la fuente activa (local, YouTube o Spotify).
struct MiniPlayerView: View {
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var local: LocalPlayer
    @EnvironmentObject private var youtube: YouTubeController
    @EnvironmentObject private var spotify: SpotifyController

    private struct Info {
        let title: String
        let subtitle: String
        let artwork: UIImage?
        let isPlaying: Bool
        let icon: String
    }

    private var info: Info? {
        switch router.active {
        case .local:
            guard let t = local.current else { return nil }
            return Info(title: t.title, subtitle: t.artist, artwork: local.artwork, isPlaying: local.isPlaying, icon: "music.note")
        case .youtube:
            guard !youtube.title.isEmpty else { return nil }
            return Info(title: youtube.title, subtitle: youtube.adShowing ? "Saltando anuncio…" : youtube.artist,
                        artwork: youtube.artwork, isPlaying: youtube.isPlaying, icon: "play.rectangle.fill")
        case .spotify:
            guard !spotify.trackName.isEmpty else { return nil }
            return Info(title: spotify.trackName, subtitle: spotify.artistName, artwork: spotify.artwork,
                        isPlaying: !spotify.isPaused, icon: "dot.radiowaves.left.and.right")
        }
    }

    var body: some View {
        if let info {
            HStack(spacing: 12) {
                ArtworkView(image: info.artwork, placeholder: info.icon)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.title).font(.subheadline.bold()).lineLimit(1)
                    Text(info.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { router.previous() } label: { Image(systemName: "backward.fill") }
                Button { router.togglePlayPause() } label: {
                    Image(systemName: info.isPlaying ? "pause.fill" : "play.fill").font(.title2)
                }
                Button { router.next() } label: { Image(systemName: "forward.fill") }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
        }
    }
}

struct ArtworkView: View {
    let image: UIImage?
    let placeholder: String

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.secondary.opacity(0.2)
                    Image(systemName: placeholder).foregroundStyle(.secondary)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
