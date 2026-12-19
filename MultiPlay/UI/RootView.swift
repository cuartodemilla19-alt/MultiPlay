import SwiftUI

enum AppTab: String { case music, youtube, settings }

struct RootView: View {
    @AppStorage("tab") private var tab: AppTab = .youtube
    @State private var showPlayer = false
    @ObservedObject private var activity = Activity.shared
    @ObservedObject private var status = PlayingStatus.youtube
    @ObservedObject private var driving = DrivingMode.shared
    @ObservedObject private var voice = VoiceSearch.shared

    var body: some View {
        ZStack {
            // El reproductor de YouTube vive aquí, tapado por la app.
            YouTubePlayerHost()
                .frame(width: 200, height: 113)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Theme.background.ignoresSafeArea()
            // Las dos pestañas siguen vivas: no se pierde la búsqueda ni la lista al cambiar.
            MusicView(showPlayer: $showPlayer)
                .opacity(tab == .music ? 1 : 0)
                .allowsHitTesting(tab == .music)
                .accessibilityHidden(tab != .music)
            YouTubeView(showPlayer: $showPlayer)
                .opacity(tab == .youtube ? 1 : 0)
                .allowsHitTesting(tab == .youtube)
                .accessibilityHidden(tab != .youtube)
            if tab == .settings {
                SettingsView()
            }
        }
        .overlay(alignment: .top) { notice }
        .overlay {
            if voice.state != .idle && !driving.isOn {
                VoiceOverlay(voice: voice)
            }
        }
        .animation(.easeOut(duration: 0.2), value: voice.state)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                MiniPlayer(showPlayer: $showPlayer)
                TabBar(tab: $tab)
            }
            .background(.ultraThinMaterial)
            .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 0.5) }
        }
        .playerPresenter(isShown: $showPlayer)
        .fullScreenCover(isPresented: $driving.isOn) { DrivingView() }
        .tint(Theme.cyan)
    }

    /// Avisos breves («Añadida a la cola», «No disponible…»).
    private var notice: some View {
        ZStack {
            if let text = status.notice {
                Text(text)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.horizontal, 24)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: status.notice)
    }
}

/// El reproductor a pantalla completa de lo que suena, con el aspecto elegido (moderno o casete).
struct PlayerScreen: View {
    @ObservedObject private var activity = Activity.shared

    var body: some View {
        if activity.source == .youtube {
            StyledPlayer(player: YouTubePlayer.shared)
        } else {
            StyledPlayer(player: LocalPlayer.shared)
        }
    }
}

struct StyledPlayer<P: PlayerControls>: View {
    let player: P
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        ZStack {
            switch settings.playerStyle {
            case .cassette: CassettePlayerView(player: player).transition(.opacity)
            case .cd: CDPlayerView(player: player).transition(.opacity)
            case .minimal: MinimalPlayerView(player: player).transition(.opacity)
            case .modern: NowPlayingSheet(player: player).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: settings.playerStyle)
    }
}

struct TabBar: View {
    @Binding var tab: AppTab

    var body: some View {
        HStack {
            item(.youtube, title: "Unlimited", icon: "infinity")
            item(.music, title: "Tu música", icon: "music.note")
            item(.settings, title: "Ajustes", icon: "gearshape.fill")
        }
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    private func item(_ value: AppTab, title: String, icon: String) -> some View {
        let selected = tab == value
        return Button {
            guard tab != value else { return }
            Theme.tap()
            withAnimation(.easeOut(duration: 0.18)) { tab = value }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 19, weight: .semibold))
                Text(title).font(.caption2.weight(.medium))
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.tertiary))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Lo que está sonando, siempre a mano encima de las pestañas.
struct MiniPlayer: View {
    @Binding var showPlayer: Bool
    @ObservedObject private var activity = Activity.shared
    @ObservedObject private var local = LocalPlayer.shared
    @ObservedObject private var youtube = YouTubePlayer.shared

    var body: some View {
        Group {
            if activity.source == .youtube, youtube.hasTrack {
                MiniBar(player: youtube, showPlayer: $showPlayer)
            } else if activity.source == .local, local.hasTrack {
                MiniBar(player: local, showPlayer: $showPlayer)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: activity.source)
    }
}

struct MiniBar<P: PlayerControls>: View {
    @ObservedObject var player: P
    @Binding var showPlayer: Bool
    @ObservedObject private var likes = LocalLikes.shared
    @ObservedObject private var library = YouTubeLibrary.shared

    var body: some View {
        HStack(spacing: 12) {
            CoverArt(source: player.nowArtwork, size: 42, radius: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.nowTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(player.nowArtist.isEmpty ? player.sourceLabel : player.nowArtist)
                    .font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { Theme.tap(); player.toggleLike() } label: {
                Image(systemName: player.isLiked ? "heart.fill" : "heart")
                    .font(.system(size: 18))
                    .foregroundStyle(player.isLiked ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.secondary))
                    .frame(width: 34, height: 40)
            }
            .accessibilityLabel(player.isLiked ? "Quitar Me gusta" : "Me gusta")
            Button { Theme.tap(); player.toggle() } label: {
                ZStack {
                    if player.isBuffering && !player.isPlaying {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 22))
                    }
                }
                .frame(width: 40, height: 40)
            }
            .accessibilityLabel(player.isPlaying ? "Pausa" : "Reproducir")
            Button { Theme.tap(); player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 18)).frame(width: 36, height: 40)
            }
            .accessibilityLabel("Siguiente")
        }
        .buttonStyle(Pressable())
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { progress(player.duration > 0 ? player.elapsed / player.duration : 0) }
        .contentShape(Rectangle())
        .onTapGesture { showPlayer = true }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func progress(_ value: Double) -> some View {
        GeometryReader { geo in
            Capsule().fill(Theme.accent)
                .frame(width: geo.size.width * min(max(value, 0), 1), height: 2)
        }
        .frame(height: 2)
        .padding(.horizontal, 14)
    }
}
