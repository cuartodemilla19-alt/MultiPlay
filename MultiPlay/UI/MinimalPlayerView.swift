import SwiftUI

/// Reproductor minimalista: negro puro (en pantallas OLED esos píxeles quedan apagados), la carátula,
/// el título, una línea fina de progreso y tres controles. Nada más a la vista.
struct MinimalPlayerView<P: PlayerControls>: View {
    @ObservedObject var player: P
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @State private var showQueue = false
    @State private var showKaraoke = false

    private var isYouTube: Bool { player is YouTubePlayer }
    private var now: Double { scrub ?? player.elapsed }
    private var progress: Double {
        guard player.duration > 0 else { return 0 }
        let value = now / player.duration
        return value.isFinite ? min(max(value, 0), 1) : 0
    }

    var body: some View {
        GeometryReader { geo in
            if geo.size.width > geo.size.height {
                landscape(geo.size)
            } else {
                portrait(geo.size)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .allowsLandscape()
        .sheet(isPresented: $showQueue) { QueueView(player: player) }
        .fullScreenCover(isPresented: $showKaraoke) { KaraokeView() }
        .preferredColorScheme(.dark)
        .gesture(DragGesture(minimumDistance: 30).onEnded { value in
            // Deslizar hacia abajo cierra; a los lados cambia de canción.
            if value.translation.height > 120, abs(value.translation.width) < 80 {
                dismiss()
            } else if abs(value.translation.width) > 90, abs(value.translation.height) < 60 {
                Theme.tap()
                value.translation.width < 0 ? player.next() : player.previous()
            }
        })
    }

    private func portrait(_ size: CGSize) -> some View {
        let art = min(size.width - 64, size.height * 0.46)
        return VStack(spacing: 0) {
            topBar
            Spacer(minLength: 12)
            CoverArt(source: player.nowArtwork, size: art, radius: 4)
                .shadow(color: .white.opacity(0.06), radius: 30)
                .id(player.nowTitle)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.35), value: player.nowTitle)
            Spacer(minLength: 12)
            VStack(alignment: .leading, spacing: 22) {
                titles
                timeline
                controls
            }
            .frame(width: art)
            Spacer(minLength: 16)
            bottomBar.frame(width: art)
        }
        .padding(.top, 4)
        .padding(.bottom, 10)
        .frame(width: size.width, height: size.height)
    }

    private func landscape(_ size: CGSize) -> some View {
        let art = min(size.height - 40, size.width * 0.42)
        return HStack(spacing: 40) {
            CoverArt(source: player.nowArtwork, size: art, radius: 4)
                .id(player.nowTitle)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.35), value: player.nowTitle)
            VStack(alignment: .leading, spacing: 20) {
                topBar
                Spacer(minLength: 0)
                titles
                timeline
                controls
                Spacer(minLength: 0)
                bottomBar
            }
            .frame(maxWidth: 360)
        }
        .padding(.vertical, 14)
        .frame(width: size.width, height: size.height)
    }

    private var topBar: some View {
        HStack {
            Button { Theme.tap(); dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .light))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Cerrar")
            Spacer()
            PlayerStyleMenu {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .light))
                    .frame(width: 44, height: 44)
            }
        }
        .foregroundStyle(Theme.tertiary)
        .padding(.horizontal, 12)
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(player.nowTitle.isEmpty ? "Nada sonando" : player.nowTitle)
                .font(.system(size: 22, weight: .medium))
                .lineLimit(2)
            Text(player.nowArtist)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Una línea fina; al tocarla o arrastrarla se mueve la canción y se ve el tiempo.
    private var timeline: some View {
        let total = max(player.duration, 0)
        return VStack(spacing: 8) {
            GeometryReader { bar in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14)).frame(height: scrub == nil ? 2 : 4)
                    Capsule().fill(Color.white.opacity(0.9))
                        .frame(width: bar.size.width * progress, height: scrub == nil ? 2 : 4)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard total > 0 else { return }
                        if scrub == nil { Theme.tap() }
                        scrub = total * Double(min(max(value.location.x / max(bar.size.width, 1), 0), 1))
                    }
                    .onEnded { _ in
                        if let target = scrub { player.seek(to: target) }
                        scrub = nil
                    })
                .animation(.easeOut(duration: 0.15), value: scrub == nil)
            }
            .frame(height: 20)
            HStack {
                Text(Theme.time(now))
                Spacer()
                Text("-" + Theme.time(max(total - now, 0)))
            }
            .font(.system(size: 11, weight: .regular, design: .monospaced))
            .foregroundStyle(Theme.tertiary)
        }
        .accessibilityElement()
        .accessibilityLabel("Posición")
        .accessibilityValue(Theme.time(now))
        .accessibilityAdjustableAction { direction in
            player.seek(to: min(max(player.elapsed + (direction == .increment ? 10 : -10), 0), total))
        }
    }

    private var controls: some View {
        HStack {
            Button { Theme.tap(); player.previous() } label: {
                Image(systemName: "backward.end").font(.system(size: 24, weight: .ultraLight)).frame(width: 60, height: 60)
            }
            .accessibilityLabel("Anterior")
            Spacer()
            Button { Theme.tap(); player.toggle() } label: {
                ZStack {
                    if player.isBuffering && !player.isPlaying {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: player.isPlaying ? "pause" : "play")
                            .font(.system(size: 34, weight: .ultraLight))
                    }
                }
                .frame(width: 72, height: 72)
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
            }
            .accessibilityLabel(player.isPlaying ? "Pausa" : "Reproducir")
            Spacer()
            Button { Theme.tap(); player.next() } label: {
                Image(systemName: "forward.end").font(.system(size: 24, weight: .ultraLight)).frame(width: 60, height: 60)
            }
            .accessibilityLabel("Siguiente")
        }
        .foregroundStyle(.white)
        .buttonStyle(Pressable())
    }

    private var bottomBar: some View {
        HStack {
            Button { Theme.tap(); player.toggleLike() } label: {
                Image(systemName: player.isLiked ? "heart.fill" : "heart").frame(width: 44, height: 44)
            }
            .foregroundStyle(player.isLiked ? Color.white : Theme.tertiary)
            .accessibilityLabel(player.isLiked ? "Quitar Me gusta" : "Me gusta")
            Spacer()
            if isYouTube {
                Button { Theme.tap(); showKaraoke = true } label: {
                    Image(systemName: "music.mic").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Karaoke")
                Spacer()
            }
            Button { Theme.tap(); showQueue = true } label: {
                Image(systemName: "list.bullet").frame(width: 44, height: 44)
            }
            .accessibilityLabel("A continuación")
        }
        .font(.system(size: 16, weight: .light))
        .foregroundStyle(Theme.tertiary)
        .buttonStyle(Pressable())
    }
}

/// Menú para cambiar la vista del reproductor (moderna, casete, CD o minimalista).
struct PlayerStyleMenu<MenuLabel: View>: View {
    @Environment(\.switchPlayerStyle) private var switchStyle
    @ObservedObject private var settings = AppSettings.shared
    let label: () -> MenuLabel

    init(@ViewBuilder label: @escaping () -> MenuLabel) {
        self.label = label
    }

    var body: some View {
        Menu {
            Section("Vista del reproductor") {
                ForEach(AppSettings.PlayerStyle.allCases) { style in
                    Button { switchStyle(style) } label: {
                        Label(style.title, systemImage: settings.playerStyle == style ? "checkmark" : style.icon)
                    }
                }
            }
        } label: {
            label()
        }
        .simultaneousGesture(TapGesture().onEnded { Theme.tap() })
        .accessibilityLabel("Vista del reproductor")
    }
}
