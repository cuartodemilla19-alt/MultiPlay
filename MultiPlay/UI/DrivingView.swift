import AVFoundation
import SwiftUI
import UIKit

/// Modo conducción: abierto/cerrado, y se abre solo al conectar el iPhone al coche si se pide en Ajustes.
final class DrivingMode: ObservableObject {
    static let shared = DrivingMode()
    @Published var isOn = false {
        didSet { applyIdleTimer() }
    }

    private init() {
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.routeChanged() }
    }

    /// ¿Suena por el coche (CarPlay o el Bluetooth del coche)?
    static var inCar: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .carAudio }
    }

    private func routeChanged() {
        guard AppSettings.shared.drivingAutoOpen, Self.inCar, !isOn else { return }
        Log.add("Conectado al coche: modo conducción")
        isOn = true
    }

    func applyIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = isOn && AppSettings.shared.drivingKeepAwake
    }
}

/// Pantalla de conducción: botones enormes, texto grande, sin listas ni detalles.
/// Deslizar a la izquierda o a la derecha cambia de canción.
struct DrivingView: View {
    @ObservedObject private var activity = Activity.shared
    @ObservedObject private var local = LocalPlayer.shared
    @ObservedObject private var youtube = YouTubePlayer.shared

    var body: some View {
        Group {
            if activity.source == .local, local.hasTrack {
                DrivingControls(player: local)
            } else {
                DrivingControls(player: youtube)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
    }
}

struct DrivingControls<P: PlayerControls>: View {
    @ObservedObject var player: P
    @ObservedObject private var mode = DrivingMode.shared
    @ObservedObject private var library = YouTubeLibrary.shared
    @ObservedObject private var likes = LocalLikes.shared
    @ObservedObject private var timer = SleepTimer.shared
    @ObservedObject private var voice = VoiceSearch.shared
    @ObservedObject private var forYou = ForYou.shared
    @State private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 0) {
                    header
                    Spacer(minLength: 8)
                    if landscape {
                        HStack(spacing: 28) {
                            CoverArt(source: player.nowArtwork, size: min(geo.size.height * 0.45, 220), radius: 18)
                            info
                        }
                        .padding(.horizontal, 24)
                    } else {
                        CoverArt(source: player.nowArtwork, size: min(geo.size.width * 0.5, 240), radius: 22)
                        info.padding(.top, 22).padding(.horizontal, 24)
                    }
                    Spacer(minLength: 12)
                    progress.padding(.horizontal, 28)
                    buttons.padding(.top, landscape ? 14 : 30)
                    Spacer(minLength: 16)
                    footer.padding(.horizontal, 24).padding(.bottom, 12)
                }
                .offset(x: drag * 0.35)
                if voice.state != .idle { VoiceOverlay(voice: voice) }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 30)
                    .onChanged { value in
                        if abs(value.translation.width) > abs(value.translation.height) { drag = value.translation.width }
                    }
                    .onEnded { value in
                        let dx = value.translation.width
                        if dx < -90 { Theme.tap(); player.next() } else if dx > 90 { Theme.tap(); player.previous() }
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { drag = 0 }
                    }
            )
        }
    }

    private var header: some View {
        HStack {
            Button { Theme.tap(); mode.isOn = false } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 22, weight: .bold))
                    .frame(width: 64, height: 56)
                    .background(Theme.surfaceStrong, in: Capsule())
            }
            .accessibilityLabel("Salir del modo conducción")
            Spacer()
            Label("Conducción", systemImage: "car.fill")
                .font(.headline)
                .foregroundStyle(Theme.secondary)
            Spacer()
            Button { Theme.tap(); voice.listenAndPlay() } label: {
                Image(systemName: "mic.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 64, height: 56)
                    .background(Theme.accent, in: Capsule())
            }
            .accessibilityLabel("Buscar con la voz")
        }
        .buttonStyle(Pressable())
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private var info: some View {
        VStack(spacing: 8) {
            Text(player.nowTitle.isEmpty ? "Nada sonando" : player.nowTitle)
                .font(.system(size: 30, weight: .bold))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.center)
            Text(player.nowArtist.isEmpty ? player.sourceLabel : player.nowArtist)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var progress: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surfaceStrong)
                Capsule().fill(Theme.accent)
                    .frame(width: geo.size.width * (player.duration > 0 ? min(max(player.elapsed / player.duration, 0), 1) : 0))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    private var buttons: some View {
        HStack(spacing: 22) {
            big("backward.fill", size: 38, box: 96, label: "Anterior") { player.previous() }
            Button { Theme.tap(); player.toggle() } label: {
                ZStack {
                    Circle().fill(Theme.accent)
                    if player.isBuffering && !player.isPlaying {
                        ProgressView().tint(.black).scaleEffect(1.6)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 52, weight: .bold))
                            .foregroundStyle(.black)
                            .offset(x: player.isPlaying ? 0 : 4)
                    }
                }
                .frame(width: 128, height: 128)
            }
            .buttonStyle(Pressable())
            .accessibilityLabel(player.isPlaying ? "Pausa" : "Reproducir")
            big("forward.fill", size: 38, box: 96, label: "Siguiente") { player.next() }
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if player.hasTrack {
                pill(player.isLiked ? "heart.fill" : "heart", "Me gusta", on: player.isLiked) { player.toggleLike() }
            }
            pill("sparkles", "Para ti", on: false) { playForYou() }
            pill("moon.fill", timer.isActive ? timer.summary : "30 min", on: timer.isActive) {
                timer.isActive ? timer.cancel() : timer.start(minutes: 30)
            }
        }
    }

    /// Pone tu mezcla «Para ti» (si aún no hay, tus favoritas en aleatorio).
    private func playForYou() {
        if !forYou.mix.isEmpty {
            YouTubePlayer.shared.play(forYou.mix, startAt: 0)
        } else if !library.favorites.isEmpty {
            YouTubePlayer.shared.play(library.favorites.shuffled(), startAt: 0)
            forYou.refreshIfStale()
        } else {
            YouTubePlayer.shared.announce("Marca canciones con ♥ y te sugeriré otras")
        }
    }

    private func big(_ icon: String, size: CGFloat, box: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button { Theme.tap(); action() } label: {
            Image(systemName: icon)
                .font(.system(size: size, weight: .bold))
                .frame(width: box, height: box)
                .background(Theme.surfaceStrong, in: Circle())
        }
        .buttonStyle(Pressable())
        .accessibilityLabel(label)
    }

    private func pill(_ icon: String, _ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Theme.tap(); action() } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 17, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .frame(height: 60)
                .foregroundStyle(on ? Color.black : Color.white)
                .background {
                    if on { Capsule().fill(Theme.accent) } else { Capsule().fill(Theme.surfaceStrong) }
                }
        }
        .buttonStyle(Pressable())
    }
}
