import SwiftUI
import UIKit

// MARK: - Motor del disco

/// Hace girar el disco: arranca poco a poco al reproducir y tarda en pararse, como un lector de CD.
/// Con el dedo se gira a mano (para moverse por la canción).
final class DiscMotor: ObservableObject {
    @Published private(set) var angle = 0.0
    var playing = false { didSet { wake() } }
    /// Vueltas por segundo al reproducir (se ajusta en el propio reproductor o en Ajustes).
    var revsPerSecond = AppSettings.defaultDiscSpeed { didSet { wake() } }
    /// Girándolo con el dedo: el motor suelta el disco.
    var holding = false { didSet { wake() } }

    /// Grados por segundo al reproducir con la velocidad de fábrica.
    static let playSpeed = 360.0 * AppSettings.defaultDiscSpeed

    private(set) var speed = 0.0
    private var last: CFTimeInterval = 0
    private var link: CADisplayLink?

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: Ticker(self), selector: #selector(Ticker.step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
        wake()
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    /// Diferencia entre dos ángulos por el camino corto (−180…180).
    static func shortestTurn(from a: Double, to b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    /// Girar a mano.
    func turn(by degrees: Double) {
        angle = (angle + degrees).truncatingRemainder(dividingBy: 360)
    }

    /// Velocidad siguiente: se acerca a la de destino (arranca en ~0,6 s y se para en ~1,2 s).
    static func approach(_ speed: Double, playing: Bool, dt: Double, top: Double = playSpeed) -> Double {
        let target = playing ? top : 0
        let lag = target > speed ? 0.6 : 1.2
        return speed + (target - speed) * min(1, dt / lag * 3)
    }

    private func wake() {
        last = 0
        link?.isPaused = false
    }

    fileprivate func step(_ link: CADisplayLink) {
        let dt = last == 0 ? 1.0 / 60 : min(link.timestamp - last, 0.1)
        last = link.timestamp
        let spinning = playing && !holding && revsPerSecond > 0
        speed = holding ? 0 : Self.approach(speed, playing: spinning, dt: dt, top: revsPerSecond * 360)
        if !spinning && abs(speed) < 1 {
            speed = 0
            link.isPaused = true                       // parado: no gasta batería
            return
        }
        angle = (angle + speed * dt).truncatingRemainder(dividingBy: 360)
    }

    private final class Ticker: NSObject {
        weak var motor: DiscMotor?
        init(_ motor: DiscMotor) { self.motor = motor }
        @objc func step(_ link: CADisplayLink) {
            guard let motor else { link.invalidate(); return }
            motor.step(link)
        }
    }
}

/// Un anillo (círculo con agujero), para recortar la carátula impresa en el disco.
struct Ring: Shape {
    /// Radio del agujero, como fracción del radio.
    var inner: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addEllipse(in: rect)
        let r = min(rect.width, rect.height) / 2 * inner
        path.addEllipse(in: CGRect(x: rect.midX - r, y: rect.midY - r, width: r * 2, height: r * 2))
        return path
    }
}

// MARK: - El reproductor

/// Reproductor de CD portátil visto desde arriba: el disco (con la carátula impresa) gira bajo la tapa
/// transparente; se puede girar con el dedo para moverse por la canción y tocar para pausar. Pantalla
/// LCD azul con los datos y teclas en el canto. OPEN levanta la tapa y muestra la cola.
struct CDPlayerView<P: PlayerControls>: View {
    @ObservedObject var player: P
    @StateObject private var motor = DiscMotor()
    @ObservedObject private var settings = AppSettings.shared
    @State private var showSpeed = false
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @State private var dragAngle: Double?
    @State private var turned = 0.0
    @State private var lidOpen = false
    @State private var showQueue = false
    @State private var showSound = false
    @State private var showKaraoke = false

    private var isYouTube: Bool { player is YouTubePlayer }
    private var now: Double { scrub ?? player.elapsed }
    private var progress: Double {
        guard player.duration > 0 else { return 0 }
        let value = now / player.duration
        return value.isFinite ? min(max(value, 0), 1) : 0
    }

    static var lcdBack: Color { Color(red: 0.55, green: 0.70, blue: 0.76) }
    static var lcdInk: Color { Color(red: 0.05, green: 0.09, blue: 0.13) }
    /// Segundos que avanza la canción por cada vuelta del disco hecha a mano.
    static var secondsPerTurn: Double { 20 }

    var body: some View {
        GeometryReader { geo in
            if geo.size.width > geo.size.height {
                landscape(geo.size)
            } else {
                portrait(geo.size)
            }
        }
        .background { CDBody() }
        .allowsLandscape()
        .sheet(isPresented: $showQueue, onDismiss: { withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { lidOpen = false } }) {
            QueueView(player: player)
        }
        .sheet(isPresented: $showSound) { EqualizerView(forYouTube: isYouTube) }
        .fullScreenCover(isPresented: $showKaraoke) { KaraokeView() }
        .sheet(isPresented: $showSpeed) {
            DiscSpeedPanel(speed: $settings.discSpeed)
                .presentationDetents([.height(250)])
                .preferredColorScheme(.dark)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            Haptics.prepare()
            motor.revsPerSecond = settings.discSpeed
            motor.playing = player.isPlaying
            motor.start()
        }
        .onDisappear { motor.stop() }
        .onChange(of: player.isPlaying) { playing in motor.playing = playing }
        .onChange(of: settings.discSpeed) { speed in motor.revsPerSecond = speed }
        .onChange(of: player.nowTitle) { _ in Haptics.latch() }
    }

    private func portrait(_ size: CGSize) -> some View {
        let disc = min(size.width - 28, size.height * 0.50)
        return VStack(spacing: 12) {
            header
            Spacer(minLength: 0)
            lid(disc)
            Spacer(minLength: 0)
            lcd
            transport
            smallKeys
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .frame(width: size.width, height: size.height)
    }

    private func landscape(_ size: CGSize) -> some View {
        let disc = min(size.height - 16, size.width * 0.50)
        return HStack(spacing: 18) {
            lid(disc)
            VStack(spacing: 10) {
                header
                Spacer(minLength: 0)
                lcd
                transport
                smallKeys
            }
            .frame(maxWidth: 380)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(width: size.width, height: size.height)
    }

    // MARK: Cabecera

    private var header: some View {
        HStack(spacing: 10) {
            Button { Haptics.button(); dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .accessibilityLabel("Cerrar")
            VStack(alignment: .leading, spacing: 0) {
                Text("PRISMA").font(.system(size: 22, weight: .heavy, design: .rounded)).tracking(3)
                    .foregroundStyle(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.6)], startPoint: .top, endPoint: .bottom))
                Text("DIGITAL AUDIO · ANTI-SKIP").font(.system(size: 7, weight: .bold)).tracking(1.4)
                    .foregroundStyle(.white.opacity(0.5))
            }
            Spacer()
            PlayerStyleMenu {
                Image(systemName: "rectangle.3.group")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
        }
    }

    // MARK: Tapa y disco

    private func lid(_ size: CGFloat) -> some View {
        let disc = size * 0.86
        return ZStack {
            // Hueco del aparato donde va el disco
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.02), Color(white: 0.10)], center: .center,
                                     startRadius: size * 0.1, endRadius: size * 0.5))
            Circle()
                .stroke(AngularGradient(colors: [Color(white: 0.75), Color(white: 0.35), Color(white: 0.85),
                                                 Color(white: 0.30), Color(white: 0.75)], center: .center),
                        lineWidth: size * 0.035)
                .padding(size * 0.0175)
            discView(disc)
                .rotationEffect(.degrees(motor.angle))
                .frame(width: disc, height: disc)
                .contentShape(Circle())
                .gesture(spin(disc))
                .onTapGesture {
                    Haptics.button()
                    player.toggle()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(player.hasTrack ? "Disco: \(player.nowTitle). Toca para \(player.isPlaying ? "pausar" : "reproducir")" : "Sin disco")
                .accessibilityAdjustableAction { direction in
                    player.seek(to: min(max(player.elapsed + (direction == .increment ? 10 : -10), 0), player.duration))
                }
            // Brillos que no giran: el arcoíris de la cara del disco y el reflejo de la tapa
            Circle()
                .fill(AngularGradient(colors: [Color.red, .yellow, .green, .cyan, .blue, .purple, .red].map { $0.opacity(0.22) },
                                      center: .center, angle: .degrees(-30)))
                .blendMode(.screen)
                .mask(Ring(inner: 0.36).fill(style: FillStyle(eoFill: true)))
                .frame(width: disc, height: disc)
                .allowsHitTesting(false)
            lidCover(size)
                .rotation3DEffect(.degrees(lidOpen ? 72 : 0), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.45)
                .opacity(lidOpen ? 0.5 : 1)
                .allowsHitTesting(false)
            openKey(size)
        }
        .frame(width: size, height: size)
    }

    private func discView(_ size: CGFloat) -> some View {
        ZStack {
            // Cara plateada
            Circle().fill(AngularGradient(colors: [Color(white: 0.86), Color(white: 0.62), Color(white: 0.92),
                                                   Color(white: 0.58), Color(white: 0.86)], center: .center))
            // Carátula impresa en la etiqueta
            if player.hasTrack {
                CoverArt(source: player.nowArtwork, size: size * 0.97, radius: 0)
                    .clipShape(Circle())
                    .mask(Ring(inner: 0.37).fill(style: FillStyle(eoFill: true)))
                    .id(player.nowTitle)
                    .transition(.opacity)
            }
            Text("PRISMA · DIGITAL AUDIO")
                .font(.system(size: max(size * 0.028, 7), weight: .heavy)).tracking(1.5)
                .foregroundStyle(.white.opacity(0.85))
                .shadow(color: .black.opacity(0.6), radius: 2)
                .offset(y: size * 0.40)
            // Zona central transparente, agujero y eje
            Circle().fill(Color.white.opacity(0.10)).frame(width: size * 0.36, height: size * 0.36)
            Circle().stroke(Color.white.opacity(0.35), lineWidth: 1).frame(width: size * 0.36, height: size * 0.36)
            Circle().fill(Color(white: 0.05)).frame(width: size * 0.15, height: size * 0.15)
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.9), Color(white: 0.45)], center: .topLeading,
                                     startRadius: 1, endRadius: size * 0.08))
                .frame(width: size * 0.11, height: size * 0.11)
            ForEach(0..<3, id: \.self) { i in
                Capsule().fill(Color(white: 0.25))
                    .frame(width: size * 0.012, height: size * 0.035)
                    .offset(y: -size * 0.04)
                    .rotationEffect(.degrees(Double(i) * 120))
            }
        }
        .animation(.easeInOut(duration: 0.4), value: player.nowTitle)
    }

    private func lidCover(_ size: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.04))
            Circle()
                .fill(LinearGradient(colors: [.white.opacity(0.22), .clear, .clear, .white.opacity(0.06)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Ellipse()
                .fill(LinearGradient(colors: [.white.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.55, height: size * 0.22)
                .offset(x: -size * 0.12, y: -size * 0.27)
                .rotationEffect(.degrees(-20))
            Circle().stroke(Color.white.opacity(0.25), lineWidth: 1.5)
        }
        .padding(size * 0.035)
    }

    private func openKey(_ size: CGFloat) -> some View {
        Button {
            Haptics.eject()
            withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { lidOpen = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { showQueue = true }
        } label: {
            Text("OPEN")
                .font(.system(size: 9, weight: .heavy)).tracking(1.2)
                .foregroundStyle(.black.opacity(0.75))
                .padding(.horizontal, 10).frame(height: 22)
                .background(Capsule().fill(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.68)], startPoint: .top, endPoint: .bottom)))
                .shadow(color: .black.opacity(0.4), radius: 0, x: 0, y: 2)
        }
        .buttonStyle(Pressable())
        .accessibilityLabel("Abrir la tapa: ver la cola")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    /// Girar el disco con el dedo: cada vuelta mueve la canción `secondsPerTurn` segundos.
    private func spin(_ size: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                let center = CGPoint(x: size / 2, y: size / 2)
                let angle = Double(atan2(value.location.y - center.y, value.location.x - center.x)) * 180 / .pi
                guard let previous = dragAngle else {
                    dragAngle = angle
                    turned = 0
                    motor.holding = true
                    scrub = player.elapsed
                    Haptics.button()
                    return
                }
                let delta = DiscMotor.shortestTurn(from: previous, to: angle)
                dragAngle = angle
                motor.turn(by: delta)
                let before = Int(turned / 15)
                turned += delta
                if Int(turned / 15) != before { Haptics.tick() }
                guard player.duration > 0 else { return }
                scrub = min(max((scrub ?? player.elapsed) + delta / 360 * Self.secondsPerTurn, 0), player.duration)
            }
            .onEnded { _ in
                if let target = scrub, abs(turned) > 5 { player.seek(to: target); Haptics.button() }
                scrub = nil
                dragAngle = nil
                motor.holding = false
            }
    }


    // MARK: Pantalla

    private var lcd: some View {
        let total = max(player.duration, 0)
        let ink = Self.lcdInk
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(player.trackCount > 0 ? String(format: "TRACK %02ld", player.trackNumber) : "TRACK --")
                Text(player.trackCount > 0 ? String(format: "/%02ld", player.trackCount) : "").opacity(0.6)
                Spacer(minLength: 4)
                Text(isYouTube ? "UNL" : "CD").opacity(player.hasTrack ? 1 : 0.15)
                Text("SHUF").opacity(player.shuffle ? 1 : 0.15)
                Text(player.repeatMode == .one ? "RPT1" : "RPT").opacity(player.repeatMode != .off ? 1 : 0.15)
                Text(!player.hasTrack ? "■" : player.isPlaying ? "▶" : (player.isBuffering ? "…" : "❚❚"))
            }
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text(Theme.time(now)).font(.system(size: 30, weight: .semibold, design: .monospaced))
                Text("-" + Theme.time(max(total - now, 0))).font(.system(size: 11, weight: .bold, design: .monospaced)).opacity(0.7)
                Spacer(minLength: 0)
                LevelMeter(active: player.isPlaying, color: ink).frame(width: 70, height: 14)
            }
            Marquee(text: player.nowTitle.isEmpty ? "NO DISC" : player.nowTitle.uppercased(),
                    font: .system(size: 14, weight: .bold, design: .monospaced), active: player.isPlaying)
                .frame(height: 18)
            Text(player.nowArtist.isEmpty ? " " : player.nowArtist.uppercased())
                .font(.system(size: 10, weight: .semibold, design: .monospaced)).lineLimit(1).opacity(0.75)
            SegmentBar(value: progress, color: ink, segments: 32)
                .frame(height: 6)
                .padding(.top, 2)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Self.lcdBack)
                // Luz de fondo: se enciende al sonar
                .overlay(RadialGradient(colors: [.white.opacity(player.isPlaying ? 0.28 : 0.05), .clear],
                                        center: .center, startRadius: 4, endRadius: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)))
                .animation(.easeInOut(duration: 0.5), value: player.isPlaying)
        }
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .stroke(LinearGradient(colors: [.black.opacity(0.8), .white.opacity(0.25)], startPoint: .top, endPoint: .bottom), lineWidth: 3))
        .accessibilityElement(children: .combine)
    }

    // MARK: Teclas

    private var transport: some View {
        HStack(spacing: 14) {
            CDKey(symbol: "backward.end.fill", label: "Anterior", size: 54) { player.previous() }
            CDKey(symbol: player.isPlaying ? "pause.fill" : "play.fill", label: player.isPlaying ? "Pausa" : "Reproducir",
                  size: 72, lit: player.isPlaying) {
                let willPlay = !player.isPlaying
                player.toggle()
                if willPlay { Haptics.latch() }
            }
            CDKey(symbol: "forward.end.fill", label: "Siguiente", size: 54) { player.next() }
            CDKey(symbol: "stop.fill", label: "Parar", size: 46) {
                if player.isPlaying { player.toggle() }
                player.seek(to: 0)
            }
        }
    }

    private var smallKeys: some View {
        HStack {
            small(player.isLiked ? "heart.fill" : "heart", on: player.isLiked,
                  label: player.isLiked ? "Quitar Me gusta" : "Me gusta") { player.toggleLike() }
            Spacer()
            small("shuffle", on: player.shuffle, label: "Aleatorio") { player.toggleShuffle() }
            Spacer()
            small(player.repeatMode == .one ? "repeat.1" : "repeat", on: player.repeatMode != .off, label: "Repetir") {
                player.cycleRepeat()
            }
            Spacer()
            small("speedometer", on: settings.discSpeed != AppSettings.defaultDiscSpeed, label: "Velocidad del disco") { showSpeed = true }
            Spacer()
            small("slider.vertical.3", on: false, label: "Ecualizador") { showSound = true }
            if isYouTube {
                Spacer()
                small("music.mic", on: false, label: "Karaoke") { showKaraoke = true }
            }
            Spacer()
            small("list.bullet", on: false, label: "A continuación") { showQueue = true }
        }
        .padding(.horizontal, 4)
    }

    private func small(_ symbol: String, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.button()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(on ? Color(red: 0.45, green: 0.80, blue: 1.0) : .white.opacity(0.75))
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.white.opacity(0.07)))
        }
        .buttonStyle(Pressable())
        .accessibilityLabel(label)
    }
}

/// Para elegir lo rápido que gira el disco: deslizador y unas cuantas velocidades rápidas.
struct DiscSpeedPanel: View {
    @Binding var speed: Double

    static let presets: [(String, Double)] = [("Quieto", 0), ("Lenta", 0.5), ("Normal", AppSettings.defaultDiscSpeed),
                                               ("Rápida", 2.5), ("Turbo", 4)]

    static func describe(_ speed: Double) -> String {
        speed <= 0 ? "Quieto" : String(format: "%.1f vueltas por segundo", speed).replacingOccurrences(of: ".", with: ",")
    }

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Image(systemName: "opticaldisc").foregroundStyle(Theme.secondary)
                Text("Velocidad del disco").font(.headline)
                Spacer()
                Text(Self.describe(speed)).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.secondary)
            }
            HStack(spacing: 10) {
                Image(systemName: "tortoise.fill").foregroundStyle(Theme.tertiary)
                Slider(value: $speed, in: AppSettings.discSpeedRange, step: 0.1,
                       onEditingChanged: { editing in if !editing { Haptics.tick() } })
                .tint(Color(red: 0.45, green: 0.80, blue: 1.0))
                .accessibilityLabel("Velocidad del disco")
                .accessibilityValue(Self.describe(speed))
                Image(systemName: "hare.fill").foregroundStyle(Theme.tertiary)
            }
            HStack(spacing: 8) {
                ForEach(Self.presets.indices, id: \.self) { i in
                    let preset = Self.presets[i]
                    let chosen = abs(speed - preset.1) < 0.05
                    Button {
                        Haptics.button()
                        withAnimation(.easeOut(duration: 0.2)) { speed = preset.1 }
                    } label: {
                        Text(preset.0)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(chosen ? .black : .white)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(Capsule().fill(chosen ? Color(red: 0.45, green: 0.80, blue: 1.0) : Color.white.opacity(0.1)))
                    }
                    .buttonStyle(Pressable())
                }
            }
        }
        .padding(20)
    }
}

/// Tecla redonda plateada del canto del reproductor de CD.
struct CDKey: View {
    let symbol: String
    let label: String
    var size: CGFloat
    var lit = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.keyDown()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size * 0.32, weight: .heavy))
                .foregroundStyle(lit ? Color(red: 0.10, green: 0.45, blue: 0.75) : Color(white: 0.18))
                .frame(width: size, height: size)
                .background(
                    Circle().fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.66)], startPoint: .top, endPoint: .bottom))
                )
                .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1).padding(1))
                .overlay(Circle().stroke(Color.black.opacity(0.45), lineWidth: 1))
                .shadow(color: .black.opacity(0.5), radius: 0, x: 0, y: 3)
                .shadow(color: lit ? Color(red: 0.3, green: 0.7, blue: 1.0).opacity(0.6) : .clear, radius: 8)
        }
        .buttonStyle(Pressable())
        .accessibilityLabel(label)
    }
}

/// Carcasa del reproductor de CD: grafito con un leve brillo circular, a toda la pantalla.
struct CDBody: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.22), Color(white: 0.08)], startPoint: .top, endPoint: .bottom)
            AngularGradient(colors: [.white.opacity(0.0), .white.opacity(0.05), .white.opacity(0.0),
                                     .white.opacity(0.04), .white.opacity(0.0)], center: UnitPoint(x: 0.5, y: 0.3))
            RadialGradient(colors: [.white.opacity(0.10), .clear], center: UnitPoint(x: 0.2, y: 0.05),
                           startRadius: 10, endRadius: 500)
        }
        .ignoresSafeArea()
    }
}
