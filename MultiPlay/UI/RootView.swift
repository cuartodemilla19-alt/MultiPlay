import SwiftUI

enum AppTab { case music, youtube }

struct RootView: View {
    @State private var tab: AppTab = .music
    @State private var showPlayer = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            // Las dos pestañas siguen vivas: YouTube no se recarga ni se corta al cambiar.
            MusicView(showPlayer: $showPlayer)
                .opacity(tab == .music ? 1 : 0)
                .allowsHitTesting(tab == .music)
                .accessibilityHidden(tab != .music)
            YouTubeView()
                .opacity(tab == .youtube ? 1 : 0)
                .allowsHitTesting(tab == .youtube)
                .accessibilityHidden(tab != .youtube)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                MiniPlayer(tab: $tab, showPlayer: $showPlayer)
                TabBar(tab: $tab)
            }
            .background(.ultraThinMaterial)
            .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 0.5) }
        }
        .sheet(isPresented: $showPlayer) {
            NowPlayingSheet()
                .presentationDragIndicator(.visible)
        }
        .tint(Theme.cyan)
    }
}

struct TabBar: View {
    @Binding var tab: AppTab

    var body: some View {
        HStack {
            item(.music, title: "Música", icon: "music.note")
            item(.youtube, title: "YouTube", icon: "play.rectangle.fill")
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
    @Binding var tab: AppTab
    @Binding var showPlayer: Bool
    @ObservedObject private var activity = Activity.shared
    @ObservedObject private var local = LocalPlayer.shared
    @ObservedObject private var youtube = YouTubeBrowser.shared

    var body: some View {
        Group {
            if activity.source == .local, let song = local.current {
                localBar(song)
            } else if activity.source == .youtube, tab == .music, !youtube.title.isEmpty {
                youtubeBar
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: activity.source)
    }

    private func localBar(_ song: Song) -> some View {
        HStack(spacing: 12) {
            Artwork(song: song, size: 42, radius: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(song.artist).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { Theme.tap(); local.toggle() } label: {
                Image(systemName: local.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 22)).frame(width: 40, height: 40)
            }
            .accessibilityLabel(local.isPlaying ? "Pausa" : "Reproducir")
            Button { Theme.tap(); local.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 18)).frame(width: 36, height: 40)
            }
            .accessibilityLabel("Siguiente")
        }
        .buttonStyle(Pressable())
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { progress(local.duration > 0 ? local.elapsed / local.duration : 0) }
        .contentShape(Rectangle())
        .onTapGesture { showPlayer = true }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var youtubeBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surfaceStrong)
                Image(systemName: "play.rectangle.fill").foregroundStyle(Theme.accent)
            }
            .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(youtube.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("YouTube · sin anuncios").font(.caption).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 8)
            Button { Theme.tap(); youtube.toggle() } label: {
                Image(systemName: youtube.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 22)).frame(width: 40, height: 40)
            }
            .accessibilityLabel(youtube.isPlaying ? "Pausa" : "Reproducir")
        }
        .buttonStyle(Pressable())
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { tab = .youtube } }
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
