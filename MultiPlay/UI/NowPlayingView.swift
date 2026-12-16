import SwiftUI

/// Pantalla completa "Ahora suena".
struct NowPlayingView: View {
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var local: LocalPlayer
    @EnvironmentObject private var youtube: YouTubeController
    @EnvironmentObject private var spotify: SpotifyController
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?

    var body: some View {
        let info = PlaybackInfo.current(router: router, local: local, youtube: youtube, spotify: spotify)
        let playing = info?.isPlaying ?? false

        VStack(spacing: 22) {
            header(info)

            Spacer(minLength: 0)

            ArtworkView(image: info?.artwork,
                        placeholder: info.map { Theme.icon(for: $0.source) } ?? "music.note",
                        cornerRadius: 22)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 340)
                .scaleEffect(playing ? 1 : 0.86)
                .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
                .animation(.spring(response: 0.45, dampingFraction: 0.75), value: playing)

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 6) {
                Text(info?.title ?? "Nada en reproducción")
                    .font(.title2.bold())
                    .lineLimit(2)
                Text(info?.subtitle ?? "Elige algo en Biblioteca, YouTube o Spotify")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let info, info.duration > 0 {
                progress(info)
            }

            controls(playing: playing, enabled: info != nil)

            HStack(spacing: 12) {
                Image(systemName: "speaker.fill").font(.caption).foregroundStyle(.secondary)
                VolumeSlider().frame(height: 34)
                Image(systemName: "speaker.wave.3.fill").font(.caption).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 28)
        .padding(.top, 12)
        .padding(.bottom, 24)
        .background(backdrop(info).ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    // MARK: - Partes

    private func backdrop(_ info: PlaybackInfo?) -> some View {
        ZStack {
            Theme.background
            if let image = info?.artwork {
                Color.clear
                    .overlay(Image(uiImage: image).resizable().scaledToFill())
                    .clipped()
                    .blur(radius: 70)
                    .opacity(0.8)
            } else {
                Theme.gradient.opacity(0.45)
            }
            LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
        }
    }

    private func header(_ info: PlaybackInfo?) -> some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            Spacer()
            if let info {
                Label(Theme.label(for: info.source), systemImage: Theme.icon(for: info.source))
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Theme.color(for: info.source).opacity(0.3), in: Capsule())
            }
            Spacer()
            RoutePickerButton().frame(width: 44, height: 44)
        }
    }

    private func progress(_ info: PlaybackInfo) -> some View {
        let value = scrub ?? min(info.elapsed, info.duration)
        return VStack(spacing: 6) {
            Slider(value: Binding(get: { value }, set: { scrub = $0 }),
                   in: 0...info.duration,
                   onEditingChanged: { editing in
                       guard !editing, let target = scrub else { return }
                       router.seek(to: target)
                       DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { scrub = nil }
                   })
                .tint(.white)
            HStack {
                Text(Theme.time(value))
                Spacer()
                Text("-" + Theme.time(max(info.duration - value, 0)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func controls(playing: Bool, enabled: Bool) -> some View {
        HStack {
            Spacer()
            Button { router.previous() } label: {
                Image(systemName: "backward.fill").font(.system(size: 30))
            }
            Spacer()
            Button { router.togglePlayPause() } label: {
                ZStack {
                    Circle().fill(.white).frame(width: 78, height: 78)
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.black)
                        .offset(x: playing ? 0 : 3)
                }
            }
            Spacer()
            Button { router.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 30))
            }
            Spacer()
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }
}
