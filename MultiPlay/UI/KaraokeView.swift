import SwiftUI

/// Karaoke de Unlimited: la letra sincronizada a pantalla completa (la línea que toca se ilumina y
/// avanza sola), con opción de bajar la voz de la canción y de ajustar la sincronía.
struct KaraokeView: View {
    @ObservedObject private var player = YouTubePlayer.shared
    @Environment(\.dismiss) private var dismiss

    @State private var lyrics: Lyrics?
    @State private var loading = true
    @State private var failed = false
    /// Ajuste de sincronía (segundos): positivo adelanta la letra.
    @State private var shift: Double = 0
    @State private var currentLine: Int?
    @State private var userScrolledAt = Date.distantPast

    private var song: YouTubeSong? { player.current }

    var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                topBar
                content
                controls
            }
        }
        .preferredColorScheme(.dark)
        .task(id: song?.id) { await load() }
        .task(id: lyrics) { await follow() }
        .onDisappear { player.endKaraoke() }
    }

    // MARK: - Partes

    private var background: some View {
        ZStack {
            Color.black
            if let url = song?.thumbnailURL {
                RemoteArtwork(url: url, size: 320, radius: 0)
                    .scaleEffect(3)
                    .blur(radius: 50)
                    .opacity(0.45)
            }
            LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { Theme.tap(); dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 38, height: 38)
                    .background(Theme.surfaceStrong, in: Circle())
            }
            .buttonStyle(Pressable())
            .accessibilityLabel("Cerrar karaoke")
            if let song {
                RemoteArtwork(url: song.thumbnailURL, size: 40, radius: 6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.title).font(.subheadline.weight(.bold)).lineLimit(1)
                    Text(song.artist).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            Spacer()
            Label("Karaoke", systemImage: "music.mic")
                .font(.caption.weight(.heavy))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Theme.surfaceStrong, in: Capsule())
                .foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
    }

    @ViewBuilder
    private var content: some View {
        if loading {
            Spacer()
            ProgressView("Buscando la letra…").tint(.white)
            Spacer()
        } else if let lyrics, lyrics.synced {
            syncedLyrics(lyrics)
        } else if let lyrics {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Letra sin sincronizar").font(.caption.weight(.semibold)).foregroundStyle(Theme.tertiary)
                    ForEach(lyrics.lines) { line in
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
        } else {
            Spacer()
            VStack(spacing: 12) {
                Image(systemName: failed ? "wifi.exclamationmark" : "text.bubble")
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(Theme.accent)
                Text(failed ? "No se pudo buscar la letra" : "No encontré la letra de esta canción")
                    .font(.headline)
                Text(failed ? "Revisa tu conexión." : "Puedes cantarla igual: la música sigue sonando.")
                    .font(.subheadline).foregroundStyle(Theme.secondary)
                if failed {
                    PillButton(title: "Reintentar", icon: "arrow.clockwise", filled: true) { Task { await load() } }
                        .frame(width: 180)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
            Spacer()
        }
    }

    private func syncedLyrics(_ lyrics: Lyrics) -> some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        Color.clear.frame(height: geo.size.height * 0.30)
                        if currentLine == nil, let first = lyrics.lines.first {
                            CountIn(start: first.time - shift, player: player)
                        }
                        ForEach(lyrics.lines) { line in
                            KaraokeLineView(text: line.text, place: place(of: line.id),
                                            start: line.time, end: lyrics.end(of: line.id, duration: player.duration),
                                            shift: shift, player: player)
                                .id(line.id)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    // Tocar una línea: la canción va a ese punto.
                                    Haptics.tick()
                                    player.seek(to: max(line.time - shift - 0.2, 0))
                                    currentLine = line.id
                                }
                        }
                        Color.clear.frame(height: geo.size.height * 0.55)
                    }
                    .padding(.horizontal, 24)
                }
                .simultaneousGesture(DragGesture().onChanged { _ in userScrolledAt = Date() })
                .onChange(of: currentLine) { line in
                    // Si acabas de mover la letra con el dedo, espera un poco antes de seguir.
                    guard let line, Date().timeIntervalSince(userScrolledAt) > 2.5 else { return }
                    withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) {
                        proxy.scrollTo(line, anchor: UnitPoint(x: 0, y: 0.32))
                    }
                }
                .onAppear {
                    if let line = currentLine { proxy.scrollTo(line, anchor: UnitPoint(x: 0, y: 0.32)) }
                }
            }
        }
    }

    private func place(of id: Int) -> KaraokeLineView.Place {
        guard let current = currentLine else { return id == 0 ? .next : .later }
        if id == current { return .now }
        if id < current { return .sung }
        return id == current + 1 ? .next : .later
    }

    private var controls: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Button {
                    Haptics.button()
                    player.setVoiceReduced(!player.voiceReduced)
                } label: {
                    Label(player.voiceReduced ? "Voz bajada" : "Bajar la voz",
                          systemImage: player.voiceReduced ? "person.wave.2.fill" : "person.wave.2")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .foregroundStyle(player.voiceReduced ? Color.black : Color.white)
                        .background(player.voiceReduced ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.surfaceStrong),
                                    in: Capsule())
                }
                .buttonStyle(Pressable())
                .accessibilityHint("Quita casi toda la voz principal para que cantes tú")
                Spacer()
                if lyrics?.synced == true {
                    syncButton("minus", -0.5)
                    Text(shift == 0 ? "Sincronía" : String(format: "%+.1f s", shift))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Theme.secondary)
                        .frame(minWidth: 62)
                    syncButton("plus", 0.5)
                }
            }
            HStack(spacing: 44) {
                Button { Haptics.button(); player.previous() } label: {
                    Image(systemName: "backward.fill").font(.system(size: 24))
                }
                .accessibilityLabel("Anterior")
                Button { Haptics.latch(); player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 62))
                        .foregroundStyle(Theme.accent)
                }
                .accessibilityLabel(player.isPlaying ? "Pausa" : "Reproducir")
                Button { Haptics.button(); player.next() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 24))
                }
                .accessibilityLabel("Siguiente")
            }
            .buttonStyle(Pressable())
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
    }

    private func syncButton(_ symbol: String, _ step: Double) -> some View {
        Button {
            Haptics.tick()
            shift = (shift + step).rounded(toPlaces: 1)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .frame(width: 34, height: 34)
                .background(Theme.surfaceStrong, in: Circle())
        }
        .buttonStyle(Pressable())
        .accessibilityLabel(step > 0 ? "Adelantar la letra" : "Retrasar la letra")
    }

    // MARK: - Datos

    private func load() async {
        loading = true
        failed = false
        lyrics = nil
        currentLine = nil
        shift = 0
        guard let song else { loading = false; return }
        do {
            let found = try await LyricsService.lyrics(title: song.title, artist: song.artist, duration: song.duration)
            guard !Task.isCancelled, song.id == player.current?.id else { return }
            lyrics = found
            Log.add(found == nil ? "Karaoke: sin letra para «\(song.title)»"
                                 : "Karaoke: letra \(found!.synced ? "sincronizada" : "sin tiempos") de «\(song.title)»")
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
            Log.add("Karaoke: \(error.localizedDescription)")
        }
        loading = false
    }

    /// Sigue la canción: cambia la línea iluminada cuando toca (comprueba 20 veces por segundo, pero
    /// la pantalla solo se redibuja al cambiar de línea).
    private func follow() async {
        guard let lyrics, lyrics.synced else { return }
        while !Task.isCancelled {
            let line = lyrics.index(at: player.position() + shift)
            if line != currentLine { currentLine = line }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}

/// Una línea de la letra: la que toca, grande e iluminada con una barra que avanza; las cantadas,
/// apagadas; la siguiente, a medias.
struct KaraokeLineView: View {
    enum Place { case sung, now, next, later }

    let text: String
    let place: Place
    let start: Double
    let end: Double
    let shift: Double
    let player: YouTubePlayer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text.isEmpty ? "♪ ♪ ♪" : text)
                .font(.system(size: 30, weight: .heavy, design: .rounded))
                .foregroundStyle(color)
                .shadow(color: place == .now ? Theme.cyan.opacity(0.7) : .clear, radius: 14)
                .scaleEffect(place == .now ? 1 : 0.84, anchor: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if place == .now {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !player.isPlaying)) { context in
                    let t = player.position(at: context.date) + shift
                    let fraction = end > start ? min(max((t - start) / (end - start), 0), 1) : 0
                    GeometryReader { bar in
                        Capsule().fill(Color.white.opacity(0.15))
                            .overlay(alignment: .leading) {
                                Capsule().fill(Theme.accent).frame(width: bar.size.width * fraction)
                            }
                    }
                    .frame(height: 4)
                }
                .accessibilityHidden(true)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: place)
        .accessibilityAddTraits(place == .now ? .isSelected : [])
    }

    private var color: Color {
        switch place {
        case .now: return .white
        case .next: return .white.opacity(0.6)
        case .later: return .white.opacity(0.38)
        case .sung: return .white.opacity(0.25)
        }
    }
}

/// Cuenta atrás antes de la primera línea («3, 2, 1»).
private struct CountIn: View {
    let start: Double
    let player: YouTubePlayer

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 10, paused: !player.isPlaying)) { context in
            let left = start - player.position(at: context.date)
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(left <= Double(3 - i) && left > 0 ? Theme.cyan : Color.white.opacity(0.2))
                        .frame(width: 12, height: 12)
                }
                Text(left > 0 ? "Empieza en \(Int(left.rounded(.up))) s" : "")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Theme.secondary)
            }
        }
        .accessibilityHidden(true)
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10, Double(places))
        return (self * factor).rounded() / factor
    }
}
