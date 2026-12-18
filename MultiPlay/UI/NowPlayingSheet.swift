import SwiftUI

/// Reproductor a pantalla completa (igual para tu música y para YouTube).
struct NowPlayingSheet<P: PlayerControls>: View {
    @ObservedObject var player: P
    @ObservedObject private var library = YouTubeLibrary.shared
    @ObservedObject private var likes = LocalLikes.shared
    @State private var heartBurst = false
    @State private var swipe: CGFloat = 0
    @State private var addToList: YouTubeSong?
    @State private var scrub: Double?
    @State private var backdrop: UIImage?
    @State private var showQueue = false
    @State private var showSound = false
    @State private var showKaraoke = false
    @ObservedObject private var sound = SoundSettings.shared
    @ObservedObject private var timer = SleepTimer.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.switchPlayerStyle) private var switchStyle

    /// La canción de YouTube que suena (para favoritas).
    private var youtubeSong: YouTubeSong? { (player as? YouTubePlayer)?.current }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width - 56, geo.size.height * 0.42)
            VStack(spacing: 0) {
                Text(player.sourceLabel.uppercased())
                    .font(.caption2.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.secondary)
                    .padding(.top, 22)
                Spacer(minLength: 16)
                CoverArt(source: player.nowArtwork, size: side, radius: 22)
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
                    .overlay { heartOverlay(side) }
                    .scaleEffect(player.isPlaying ? 1 : 0.9)
                    .animation(.spring(response: 0.45, dampingFraction: 0.75), value: player.isPlaying)
                    .offset(x: swipe)
                    .rotationEffect(.degrees(Double(swipe) / 40))
                    // Gestos: doble toque = me gusta; deslizar = siguiente / anterior.
                    .onTapGesture(count: 2) { likeFromGesture() }
                    .gesture(coverSwipe)
                    .accessibilityHint("Toca dos veces para Me gusta. Desliza para cambiar de canción.")
                Spacer(minLength: 24)

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(player.nowTitle.isEmpty ? "—" : player.nowTitle)
                            .font(.title2.weight(.bold)).lineLimit(1)
                        Text(player.nowArtist)
                            .font(.body).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let song = youtubeSong {
                        Button { Theme.tap(); addToList = song } label: {
                            Image(systemName: "text.badge.plus")
                                .font(.system(size: 21))
                                .frame(width: 40, height: 44)
                        }
                        .buttonStyle(Pressable())
                        .accessibilityLabel("Añadir a una lista")
                    }
                    if player.hasTrack {
                        let liked = player.isLiked
                        Button { Theme.tap(); player.toggleLike() } label: {
                            Image(systemName: liked ? "heart.fill" : "heart")
                                .font(.system(size: 24))
                                .foregroundStyle(liked ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white))
                                .frame(width: 44, height: 44)
                                .scaleEffect(liked ? 1.08 : 1)
                                .animation(.spring(response: 0.3, dampingFraction: 0.5), value: liked)
                        }
                        .buttonStyle(Pressable())
                        .accessibilityLabel(liked ? "Quitar Me gusta" : "Me gusta")
                    }
                }

                scrubber.padding(.top, 22)
                controls.padding(.top, 18)
                HStack {
                    Button { Theme.tap(); showSound = true } label: {
                        Image(systemName: "slider.vertical.3")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(sound.enabled && youtubeSong == nil
                                             ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.secondary))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(Pressable())
                    .accessibilityLabel("Ecualizador")
                    .sheet(isPresented: $showSound) { EqualizerView(forYouTube: youtubeSong != nil) }
                    Spacer()
                    sleepMenu
                    Spacer()
                    Button { Theme.tap(); switchStyle(.cassette) } label: {
                        Image(systemName: "recordingtape")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Theme.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(Pressable())
                    .accessibilityLabel("Vista de casete retro")
                    if youtubeSong != nil {
                        Spacer()
                        Button { Theme.tap(); showKaraoke = true } label: {
                            Image(systemName: "music.mic")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Theme.secondary)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(Pressable())
                        .accessibilityLabel("Karaoke")
                        .fullScreenCover(isPresented: $showKaraoke) { KaraokeView() }
                    }
                    Spacer()
                    Button {
                        Theme.tap()
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { DrivingMode.shared.isOn = true }
                    } label: {
                        Image(systemName: "car.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Theme.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(Pressable())
                    .accessibilityLabel("Modo conducción")
                    Spacer()
                    Button { Theme.tap(); showQueue = true } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Theme.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(Pressable())
                    .accessibilityLabel("A continuación")
                }
                .padding(.top, 8)
                Spacer(minLength: 20)
            }
            .padding(.horizontal, 28)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background { background }
        .task(id: player.nowArtwork) { backdrop = await RemoteImages.shared.image(for: player.nowArtwork) }
        .sheet(isPresented: $showQueue) { QueueView(player: player) }
        .sheet(item: $addToList) { song in AddToPlaylistView(song: song) }
        .preferredColorScheme(.dark)
    }

    private func heartOverlay(_ side: CGFloat) -> some View {
        Image(systemName: "heart.fill")
            .font(.system(size: side * 0.32))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.4), radius: 12)
            .scaleEffect(heartBurst ? 1 : 0.4)
            .opacity(heartBurst ? 0.95 : 0)
            .allowsHitTesting(false)
    }

    private func likeFromGesture() {
        guard player.hasTrack else { return }
        if !player.isLiked { player.toggleLike() }   // doble toque solo añade, como en otras apps
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { heartBurst = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            withAnimation(.easeOut(duration: 0.25)) { heartBurst = false }
        }
    }

    private var coverSwipe: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                if abs(value.translation.width) > abs(value.translation.height) { swipe = value.translation.width }
            }
            .onEnded { value in
                let dx = value.translation.width
                if dx < -80 { Theme.tap(); player.next() } else if dx > 80 { Theme.tap(); player.previous() }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { swipe = 0 }
            }
    }

    /// Temporizador de apagado.
    private var sleepMenu: some View {
        Menu {
            if timer.isActive {
                Text(timer.summary)
                Button(role: .destructive) { timer.cancel() } label: { Label("Cancelar temporizador", systemImage: "xmark") }
            }
            Button { timer.startEndOfSong() } label: { Label("Al acabar la canción", systemImage: "music.note") }
            ForEach(SleepTimer.choices.reversed(), id: \.self) { minutes in
                Button("\(minutes) minutos") { timer.start(minutes: minutes) }
            }
        } label: {
            Image(systemName: timer.isActive ? "moon.fill" : "moon")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(timer.isActive ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.secondary))
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Temporizador")
    }

    private var background: some View {
        ZStack {
            Color.black
            if let backdrop {
                Image(uiImage: backdrop).resizable().scaledToFill()
                    .blur(radius: 60).opacity(0.55)
            } else {
                Theme.accent.opacity(0.25).blur(radius: 60)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.5), value: backdrop)
    }

    private var scrubber: some View {
        let total = max(player.duration, 1)
        let value = scrub ?? min(player.elapsed, total)
        return VStack(spacing: 6) {
            Slider(value: Binding(get: { value }, set: { scrub = $0 }), in: 0...total, onEditingChanged: { editing in
                if !editing, let target = scrub {
                    player.seek(to: target)
                    scrub = nil
                }
            })
            .tint(.white)
            HStack {
                Text(Theme.time(value))
                Spacer()
                Text("-" + Theme.time(max(total - value, 0)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Theme.secondary)
        }
    }

    private var controls: some View {
        HStack {
            Button { Theme.tap(); player.toggleShuffle() } label: {
                Image(systemName: "shuffle").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.shuffle ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.secondary))
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel("Aleatorio")
            Spacer()
            Button { Theme.tap(); player.previous() } label: {
                Image(systemName: "backward.fill").font(.system(size: 28)).frame(width: 48, height: 48)
            }
            .accessibilityLabel("Anterior")
            Spacer()
            Button { Theme.tap(); player.toggle() } label: {
                ZStack {
                    Circle().fill(.white)
                    if player.isBuffering && !player.isPlaying {
                        ProgressView().tint(.black).scaleEffect(1.3)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(.black)
                    }
                }
                .frame(width: 76, height: 76)
            }
            .accessibilityLabel(player.isPlaying ? "Pausa" : "Reproducir")
            Spacer()
            Button { Theme.tap(); player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 28)).frame(width: 48, height: 48)
            }
            .accessibilityLabel("Siguiente")
            Spacer()
            Button { Theme.tap(); player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.repeatMode == .off ? AnyShapeStyle(Theme.secondary) : AnyShapeStyle(Theme.accent))
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel("Repetir")
        }
        .buttonStyle(Pressable())
        .foregroundStyle(.white)
    }
}

/// «A continuación»: la cola. Tocar una canción salta a ella.
struct QueueView<P: PlayerControls>: View {
    @ObservedObject var player: P
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let upcoming = player.upNext
        NavigationStack {
            List {
                Section("Sonando") {
                    HStack(spacing: 12) {
                        CoverArt(source: player.nowArtwork, size: 44, radius: 6)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.nowTitle).font(.body.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1)
                            Text(player.nowArtist).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                        Spacer()
                        Equalizer(playing: player.isPlaying)
                    }
                    .listRowBackground(Color.clear)
                }
                Section("A continuación") {
                    if upcoming.isEmpty {
                        Text("No hay más canciones en la cola.")
                            .font(.subheadline).foregroundStyle(Theme.secondary)
                            .listRowBackground(Color.clear)
                    }
                    ForEach(upcoming) { entry in
                        Button {
                            Theme.tap()
                            player.jump(to: entry.position)
                        } label: {
                            HStack(spacing: 12) {
                                CoverArt(source: entry.artwork, size: 44, radius: 6)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title).font(.body).foregroundStyle(.white).lineLimit(1)
                                    Text(entry.artist).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Cola")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}
