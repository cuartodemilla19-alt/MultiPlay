import SwiftUI

/// Pantalla completa "Ahora suena": carátula o vídeo (YouTube, como YouTube Music),
/// barra de progreso, controles, Me gusta, letra, ecualizador, temporizador, velocidad y cola.
struct NowPlayingView: View {
    enum Panel: String, Identifiable {
        case queue, lyrics, equalizer
        var id: String { rawValue }
    }

    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: UserLibrary
    @EnvironmentObject private var effects: AudioEffects
    @EnvironmentObject private var youtube: YouTubeController
    @EnvironmentObject private var spotify: SpotifyController
    @Environment(\.dismiss) private var dismiss
    @State private var panel: Panel?

    var body: some View {
        let info = PlaybackInfo.current(router: router, player: player, youtube: youtube, spotify: spotify)
        let playing = info?.isPlaying ?? false
        let isYouTube = info?.engine == .player && info?.item?.kind == .youtube
        let showVideo = isYouTube && player.videoMode

        VStack(spacing: 0) {
            header(info)
            if isYouTube {
                ModeSwitch(video: $player.videoMode)
                    .padding(.top, 6)
            }
            Spacer(minLength: 12)
            if showVideo {
                VideoSurface()
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.6))
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
                    // Viendo un vídeo la pantalla no se apaga sola (como en YouTube).
                    .keepScreenAwake(playing)
            } else {
                ArtworkView(image: info?.artwork, placeholder: info?.icon ?? "music.note", cornerRadius: 22)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 360)
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.6))
                    .background {
                        // Halo de luz con el color de la carátula (degradado radial: barato de animar).
                        GeometryReader { geo in
                            let tint = ArtworkPalette.color(for: info?.artwork)
                            RadialGradient(colors: [tint.opacity(0.95), tint.opacity(0.35), .clear],
                                           center: .center, startRadius: geo.size.width * 0.3,
                                           endRadius: geo.size.width * 0.78)
                                .frame(width: geo.size.width * 1.6, height: geo.size.height * 1.6)
                                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                                .opacity(playing ? 1 : 0.4)
                        }
                        .allowsHitTesting(false)
                    }
                    .scaleEffect(playing || info == nil ? 1 : 0.9)
                    .animation(.spring(response: 0.45, dampingFraction: 0.8), value: playing)
                    .gesture(
                        DragGesture(minimumDistance: 30).onEnded { g in
                            guard abs(g.translation.width) > abs(g.translation.height) else { return }
                            if g.translation.width < -60 { router.next() } else if g.translation.width > 60 { router.previous() }
                        }
                    )
            }
            Spacer(minLength: 20)
            titleRow(info)
                .padding(.bottom, 14)
            progress(info)
            noticeLine(info)
            controls(info)
                .padding(.top, 6)
            if info?.engine == .player {
                UpNextChip { panel = .queue }
                    .padding(.top, 12)
            }
            footer(info)
                .padding(.top, info?.engine == .player ? 10 : 18)
        }
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .foregroundStyle(.white)
        .background(
            ZStack {
                AuroraBackground(tint: ArtworkPalette.color(for: info?.artwork))
                LinearGradient(colors: [ArtworkPalette.color(for: info?.artwork).opacity(0.45), .clear],
                               startPoint: .top, endPoint: .center)
                    .ignoresSafeArea()
            }
            .animation(.easeInOut(duration: 0.6), value: info?.title)
        )
        .preferredColorScheme(.dark)
        .sheet(item: $panel) { p in
            Group {
                switch p {
                case .queue: QueueSheet()
                case .lyrics: LyricsSheet()
                case .equalizer: EqualizerView()
                }
            }
            .appEnvironment()
        }
    }

    // MARK: - Partes

    private func header(_ info: PlaybackInfo?) -> some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .frame(width: 40, height: 40)
            }
            Spacer()
            VStack(spacing: 3) {
                Eyebrow(text: "Reproduciendo desde", color: .white.opacity(0.55))
                Text(info?.context ?? "Prisma")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            Spacer()
            Menu {
                if let item = info?.item {
                    ItemMenuItems(item: item, includeQueueActions: info?.engine != .player)
                }
                if info?.item?.kind == .youtube || info?.engine == .browser {
                    Button { openBrowser() } label: {
                        Label("Abrir en la pestaña YouTube", systemImage: "safari")
                    }
                }
                Button { panel = .equalizer } label: {
                    Label("Ecualizador y sonido", systemImage: "slider.vertical.3")
                }
                Button { panel = .queue } label: {
                    Label("Cola de reproducción", systemImage: "list.bullet")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.title3.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
    }

    private func titleRow(_ info: PlaybackInfo?) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(info?.title ?? "Nada en reproducción")
                    .font(.system(size: 23, weight: .semibold))
                    .tracking(-0.3)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if let info {
                        Image(systemName: info.icon)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(info.color)
                    }
                    Text(info?.subtitle ?? "Busca algo para escuchar")
                        .lineLimit(1)
                }
                .font(.body)
                .foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 0)
            if let item = info?.item {
                Menu {
                    Button { Prompt.newPlaylist(with: [item]) } label: {
                        Label("Nueva playlist…", systemImage: "plus")
                    }
                    ForEach(library.playlists) { list in
                        Button {
                            let added = library.add([item], to: list.id)
                            AppState.shared.toast(added > 0 ? "Añadida a «\(list.name)»" : "Ya estaba en «\(list.name)»")
                        } label: {
                            Label(list.name, systemImage: library.contains(item, in: list.id) ? "checkmark" : "music.note.list")
                        }
                    }
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.title2)
                        .frame(width: 40, height: 44)
                }
                let liked = library.isLiked(item)
                Button { library.toggleLike(item) } label: {
                    Image(systemName: liked ? "heart.fill" : "heart")
                        .font(.title2)
                        .foregroundStyle(liked ? Theme.accent : Color.white)
                        .frame(width: 40, height: 44)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func progress(_ info: PlaybackInfo?) -> some View {
        if info?.isLive == true {
            VStack(spacing: 6) {
                ProgressLine(progress: 1, color: info?.color ?? .white)
                    .frame(height: 4)
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 7, height: 7)
                        .shadow(color: .red, radius: 4)
                    Eyebrow(text: "En directo", color: .white.opacity(0.85))
                    Spacer()
                }
                .foregroundStyle(.white.opacity(0.8))
            }
            .padding(.vertical, 8)
        } else {
            switch info?.engine {
            case .browser:
                PlayerScrubBar(progress: youtube.browserProgress) { router.seek(to: $0) }
            case .spotify:
                ScrubBar(elapsed: 0, duration: 0) { _ in }.disabled(true)
            default:
                PlayerScrubBar(progress: player.progress) { router.seek(to: $0) }
            }
        }
    }

    @ViewBuilder
    private func noticeLine(_ info: PlaybackInfo?) -> some View {
        if let notice = info?.notice {
            HStack(spacing: 6) {
                if info?.isError == true {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else {
                    ProgressView().controlSize(.small).tint(.white)
                }
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        }
    }

    private func controls(_ info: PlaybackInfo?) -> some View {
        let enabled = info != nil
        let isPlayer = info?.engine == .player
        let playing = info?.isPlaying ?? false
        return HStack {
            Button { player.shuffle.toggle() } label: {
                Image(systemName: "shuffle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(player.shuffle ? Theme.accent : Color.white)
                    .frame(width: 44, height: 44)
            }
            .disabled(!isPlayer)
            .opacity(isPlayer ? 1 : 0.35)
            Spacer()
            Button { router.previous() } label: {
                Image(systemName: "backward.end.fill").font(.system(size: 26, weight: .light))
                    .frame(width: 54, height: 54)
            }
            Spacer()
            Button { router.togglePlayPause() } label: {
                ZStack {
                    Circle()
                        .fill(Theme.gradient)
                        .frame(width: 74, height: 74)
                        .shadow(color: Theme.accent.opacity(playing ? 0.6 : 0.25), radius: playing ? 22 : 10)
                    Circle()
                        .strokeBorder(Color.white.opacity(0.4), lineWidth: 0.8)
                        .frame(width: 74, height: 74)
                    if isPlayer && player.isBuffering && !player.isPlaying && !player.isError {
                        ProgressView().tint(.black).scaleEffect(1.3)
                    } else {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.black.opacity(0.85))
                            .offset(x: playing ? 0 : 3)
                    }
                }
                .animation(.easeInOut(duration: 0.3), value: playing)
            }
            Spacer()
            Button { router.next() } label: {
                Image(systemName: "forward.end.fill").font(.system(size: 26, weight: .light))
                    .frame(width: 54, height: 54)
            }
            Spacer()
            Button { cycleRepeat() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(player.repeatMode == .off ? Color.white : Theme.accent)
                    .frame(width: 44, height: 44)
            }
            .disabled(!isPlayer)
            .opacity(isPlayer ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }

    private func footer(_ info: PlaybackInfo?) -> some View {
        let isPlayer = info?.engine == .player
        return HStack(spacing: 0) {
            RoutePickerButton().frame(width: 34, height: 34)
            Spacer()
            if isPlayer, let item = info?.item, !item.isLive {
                footerButton("quote.bubble") { panel = .lyrics }
                Spacer()
            }
            SleepTimerMenu()
            Spacer()
            if isPlayer && info?.isLive == false {
                SpeedMenu()
                Spacer()
            }
            footerButton(effects.isActive ? "slider.vertical.3" : "slider.horizontal.3",
                         tint: effects.isActive ? Theme.accent : .white) { panel = .equalizer }
            Spacer()
            footerButton("list.bullet") { panel = .queue }
        }
        .buttonStyle(.plain)
    }

    private func footerButton(_ symbol: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
        }
    }

    private func cycleRepeat() {
        switch player.repeatMode {
        case .off: player.repeatMode = .all
        case .all: player.repeatMode = .one
        case .one: player.repeatMode = .off
        }
    }

    private func openBrowser() {
        app.tab = .youtube
        dismiss()
    }
}

// MARK: - A continuación

/// Lo que sonará después (de la cola o de las sugeridas); al tocarlo se abre la cola.
private struct UpNextChip: View {
    @EnvironmentObject private var player: Player
    let open: () -> Void

    var body: some View {
        let queued = player.upNext.first
        let suggested = queued == nil ? player.suggestions.first : nil
        if let item = queued ?? suggested {
            Button(action: open) {
                HStack(spacing: 10) {
                    ItemArtwork(item: item, cornerRadius: 6)
                        .frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(queued != nil ? "A CONTINUACIÓN"
                             : (player.autoRadio ? "SUGERIDA · SONARÁ DESPUÉS" : "SUGERIDA"))
                            .font(.system(size: 9, weight: .bold))
                            .tracking(1.2)
                            .foregroundStyle(Theme.accent)
                        Text(item.artist.isEmpty ? item.title : "\(item.title) · \(item.artist)")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "list.bullet")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.6))
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Canción / Vídeo

/// Mientras se ve un vídeo sonando, el iPhone no se bloquea solo.
private struct KeepScreenAwake: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        content
            .onAppear { set(on) }
            .onChange(of: on) { set($0) }
            .onDisappear { set(false) }
    }

    private func set(_ value: Bool) {
        if UIApplication.shared.isIdleTimerDisabled != value { UIApplication.shared.isIdleTimerDisabled = value }
    }
}

extension View {
    func keepScreenAwake(_ on: Bool) -> some View { modifier(KeepScreenAwake(on: on)) }
}

/// Selector "Canción | Vídeo", como en YouTube Music.
struct ModeSwitch: View {
    @Binding var video: Bool
    var compact = false
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            option("Canción", selected: !video) { video = false }
            option("Vídeo", selected: video) { video = true }
        }
        .padding(3)
        .background(Color.white.opacity(0.06), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.6))
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: video)
    }

    private func option(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: compact ? 12 : 13, weight: .semibold))
                .foregroundStyle(selected ? Color.black.opacity(0.85) : Color.white.opacity(0.75))
                .padding(.horizontal, compact ? 14 : 18)
                .padding(.vertical, compact ? 5 : 6)
                .background {
                    if selected {
                        Capsule().fill(Theme.gradient)
                            .shadow(color: Theme.accent.opacity(0.5), radius: 8)
                            .matchedGeometryEffect(id: "mode", in: ns)
                    }
                }
        }
        .buttonStyle(.plain)
    }
}

/// El reproductor de YouTube, mostrando solo el vídeo.
private struct VideoSurface: View {
    @EnvironmentObject private var player: Player   // cambia el vídeo mostrado si la canción pasa de motor
    @EnvironmentObject private var youtube: YouTubeController

    var body: some View {
        let surface = YouTubeBackend.surfaceWebView
        WebViewHost(webView: surface, interactive: true)
            .id(ObjectIdentifier(surface))
            .background(Color.black)
            .onAppear { youtube.setVideoLayout(true) }
            .onDisappear { youtube.setVideoLayout(false) }
    }
}

/// Barra de progreso que solo se redibuja ella (dos veces por segundo).
struct PlayerScrubBar: View {
    @ObservedObject var progress: PlaybackProgress
    let onSeek: (Double) -> Void

    var body: some View {
        ScrubBar(elapsed: progress.elapsed, duration: progress.duration, onSeek: onSeek)
            .disabled(progress.duration <= 0)
    }
}

// MARK: - Temporizador y velocidad

struct SleepTimerMenu: View {
    @EnvironmentObject private var player: Player

    var body: some View {
        Menu {
            if player.sleepEnd != nil || player.sleepAfterTrack {
                Button(role: .destructive) { player.cancelSleep() } label: {
                    Label("Desactivar temporizador", systemImage: "xmark")
                }
            }
            Button { player.sleepAtEndOfTrack() } label: {
                Label("Al terminar la canción", systemImage: "music.note")
            }
            ForEach([5, 10, 15, 30, 45, 60, 90], id: \.self) { m in
                Button("\(m) minutos") { player.setSleepTimer(minutes: m) }
            }
        } label: {
            if let end = player.sleepEnd {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Label(Theme.time(max(0, end.timeIntervalSince(context.date))), systemImage: "moon.zzz.fill")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                .frame(height: 36)
            } else {
                Image(systemName: player.sleepAfterTrack ? "moon.zzz.fill" : "moon.zzz")
                    .font(.title3)
                    .foregroundStyle(player.sleepAfterTrack ? Theme.accent : Color.white)
                    .frame(width: 36, height: 36)
            }
        }
    }
}

struct SpeedMenu: View {
    @EnvironmentObject private var effects: AudioEffects

    var body: some View {
        Menu {
            Picker("Velocidad", selection: $effects.speed) {
                ForEach(AudioEffects.speeds, id: \.self) { s in
                    Text(Self.label(s)).tag(s)
                }
            }
        } label: {
            Text(Self.label(effects.speed))
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(effects.speed == 1 ? Color.white : Theme.accent)
                .frame(minWidth: 36, minHeight: 36)
        }
    }

    static func label(_ s: Float) -> String {
        let text = s == Float(Int(s)) ? String(Int(s)) : String(format: "%g", s)
        return text.replacingOccurrences(of: ".", with: ",") + "×"
    }
}

// MARK: - Cola

/// "Sonando ahora" y "A continuación": tocar para saltar, arrastrar para ordenar, deslizar para quitar.
struct QueueSheet: View {
    @EnvironmentObject private var router: AudioRouter
    @EnvironmentObject private var player: Player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if router.active != .player {
                    Text(router.active == .spotify
                         ? "La cola de Spotify se gestiona en la app de Spotify."
                         : "Estás viendo un vídeo en el navegador de YouTube: la cola la gestiona la propia página.")
                        .foregroundStyle(Theme.secondaryText)
                        .listRowBackground(Color.clear)
                }
                if let current = player.current {
                    Section {
                        ItemRow(item: current, showsMenu: false) {}
                            .listRowBackground(Color.clear)
                    } header: {
                        sectionHeader("Sonando ahora")
                    }
                }
                let next = player.upNext
                if !next.isEmpty {
                    Section {
                        ForEach(Array(next.enumerated()), id: \.offset) { offset, item in
                            ItemRow(item: item, showsMenu: false) {
                                player.jump(to: player.index + 1 + offset)
                            }
                            .listRowBackground(Color.clear)
                        }
                        .onDelete { player.removeUpNext(at: $0) }
                        .onMove { player.moveUpNext(from: $0, to: $1) }
                    } header: {
                        HStack {
                            sectionHeader("A continuación · \(player.context)")
                            Spacer()
                            Button("Vaciar") { player.clearUpNext() }
                                .font(.subheadline)
                                .foregroundStyle(Theme.secondaryText)
                                .textCase(nil)
                        }
                    }
                }
                if router.active == .player && !player.suggestions.isEmpty {
                    Section {
                        ForEach(player.suggestions) { item in
                            ItemRow(item: item, showsMenu: false) { player.playSuggestion(item) }
                                .listRowBackground(Color.clear)
                                .swipeActions(edge: .trailing) {
                                    Button { player.queueSuggestion(item) } label: {
                                        Label("A la cola", systemImage: "text.badge.plus")
                                    }
                                    .tint(Theme.accent)
                                }
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: 2) {
                            sectionHeader(player.suggestionsTitle)
                            Text(player.autoRadio
                                 ? "Sonarán al acabar la cola. Desliza para añadir una a la cola."
                                 : "Toca una para escucharla o desliza para añadirla a la cola.")
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .textCase(nil)
                        }
                    }
                }
                if player.current != nil {
                    Section {
                        Toggle(isOn: $player.autoRadio) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Reproducción automática")
                                Text("Al acabar la cola sigue con las sugeridas.")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .tint(Theme.accent)
                        .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .auroraBackground()
            .navigationTitle("Cola")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    EditButton()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(.white)
            .textCase(nil)
            .lineLimit(1)
    }
}

// MARK: - Letra

/// Letra sincronizada (LRCLIB): la línea actual se resalta y se sigue sola; toca una línea para saltar.
struct LyricsSheet: View {
    @EnvironmentObject private var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var lyrics: Lyrics?
    @State private var loading = true

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView().tint(.white)
                } else if let lyrics {
                    if lyrics.isSynced {
                        SyncedLyricsView(lyrics: lyrics, progress: player.progress) { player.seek(to: $0) }
                    } else {
                        ScrollView {
                            Text(lyrics.plain)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(20)
                        }
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "quote.bubble").font(.largeTitle)
                        Text("No hay letra para esta canción").font(.headline)
                        Text("Las letras vienen de LRCLIB, una base de datos abierta.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .foregroundStyle(.white)
                    .padding()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ArtworkPalette.color(for: player.artwork).ignoresSafeArea())
            .navigationTitle(player.current?.title ?? "Letra")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Cerrar") { dismiss() } }
            }
            .task(id: player.current?.id) {
                guard let item = player.current else {
                    loading = false
                    return
                }
                loading = true
                lyrics = await LyricsService.lyrics(for: item)
                loading = false
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct SyncedLyricsView: View {
    let lyrics: Lyrics
    @ObservedObject var progress: PlaybackProgress
    let onSeek: (Double) -> Void

    var body: some View {
        let currentLine = lyrics.index(at: progress.elapsed)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(lyrics.lines) { line in
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(line.id == currentLine ? Color.white : Color.white.opacity(0.4))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                            .onTapGesture { onSeek(line.time) }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 40)
                .animation(.easeInOut(duration: 0.25), value: currentLine)
            }
            .onChange(of: currentLine) { line in
                guard let line else { return }
                withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(line, anchor: .center) }
            }
            .onAppear {
                if let line = currentLine { proxy.scrollTo(line, anchor: .center) }
            }
        }
    }
}
