import MediaPlayer
import SwiftUI

/// Colores de cada acabado del reproductor de casete.
struct CassetteSkin {
    let top: Color
    let bottom: Color
    let ink: Color
    let key: Color
    let stripe: Color

    init(_ finish: AppSettings.CassetteFinish) {
        switch finish {
        case .silver:
            top = Color(red: 0.86, green: 0.87, blue: 0.89); bottom = Color(red: 0.60, green: 0.61, blue: 0.64)
            ink = Color(white: 0.16); key = Color(white: 0.78); stripe = Color(red: 0.95, green: 0.45, blue: 0.15)
        case .graphite:
            top = Color(white: 0.27); bottom = Color(white: 0.11)
            ink = Color(white: 0.85); key = Color(white: 0.20); stripe = Color(red: 1.0, green: 0.70, blue: 0.20)
        case .blue:
            top = Color(red: 0.22, green: 0.40, blue: 0.70); bottom = Color(red: 0.09, green: 0.18, blue: 0.40)
            ink = .white; key = Color(red: 0.15, green: 0.28, blue: 0.52); stripe = Color(red: 1.0, green: 0.82, blue: 0.25)
        case .red:
            top = Color(red: 0.78, green: 0.18, blue: 0.17); bottom = Color(red: 0.45, green: 0.07, blue: 0.08)
            ink = .white; key = Color(red: 0.58, green: 0.11, blue: 0.11); stripe = Color(white: 0.95)
        }
    }

    static let lcdText = Color(red: 1.0, green: 0.74, blue: 0.28)
    static let lcdBack = Color(red: 0.07, green: 0.08, blue: 0.06)
}

/// Reproductor retro tipo walkman: una cinta que gira mientras suena, pantalla LCD,
/// teclas mecánicas (el PLAY se queda hundido) y contador de cinta.
struct CassettePlayerView<P: PlayerControls>: View {
    @ObservedObject var player: P
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var likes = LocalLikes.shared
    @ObservedObject private var library = YouTubeLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @State private var showQueue = false
    @State private var showSound = false

    private var skin: CassetteSkin { CassetteSkin(settings.cassetteFinish) }
    private var isYouTube: Bool { player is YouTubePlayer }
    /// Contador de cinta: segundos (de 000 a 999).
    private var counter: Int {
        let seconds = scrub ?? player.elapsed
        return seconds.isFinite ? Int(max(seconds, 0)) % 1000 : 0
    }

    private var progress: Double {
        guard player.duration > 0 else { return 0 }
        return min(max((scrub ?? player.elapsed) / player.duration, 0), 1)
    }

    var body: some View {
        GeometryReader { geo in
            let inner = geo.size.width - 32 - 36
            let windowHeight = min(inner * 0.62, geo.size.height * 0.29)
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 8)
                device(inner: inner, windowHeight: windowHeight)
                    .padding(.horizontal, 16)
                Spacer(minLength: 8)
                accessories
                    .padding(.horizontal, 28)
                    .padding(.bottom, 10)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background {
            ZStack {
                Color(white: 0.05)
                RadialGradient(colors: [skin.top.opacity(0.35), .clear], center: .top, startRadius: 20, endRadius: 520)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showQueue) { QueueView(player: player) }
        .sheet(isPresented: $showSound) { EqualizerView(forYouTube: isYouTube) }
        .preferredColorScheme(.dark)
    }

    // MARK: - Partes

    private var topBar: some View {
        HStack {
            Button { Theme.tap(); dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 38, height: 38)
                    .background(Theme.surfaceStrong, in: Circle())
            }
            .accessibilityLabel("Cerrar")
            Spacer()
            Text(player.sourceLabel.uppercased())
                .font(.caption2.weight(.semibold)).tracking(1.2)
                .foregroundStyle(Theme.secondary)
            Spacer()
            Button {
                Theme.tap()
                settings.playerStyle = .modern
            } label: {
                Label("Moderno", systemImage: "rectangle.portrait")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(Theme.surfaceStrong, in: Capsule())
            }
            .accessibilityLabel("Volver a la vista moderna")
        }
        .buttonStyle(Pressable())
        .padding(.horizontal, 18)
        .padding(.top, 14)
    }

    private func device(inner: CGFloat, windowHeight: CGFloat) -> some View {
        VStack(spacing: 14) {
            // Marca y piloto
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("PRISMA")
                    .font(.system(size: 20, weight: .black, design: .rounded)).italic()
                Text("STEREO CASSETTE PLAYER")
                    .font(.system(size: 8, weight: .bold)).tracking(1)
                    .opacity(0.7)
                Spacer()
                Circle()
                    .fill(player.isPlaying ? Color.green : Color(white: 0.3))
                    .frame(width: 7, height: 7)
                    .shadow(color: player.isPlaying ? .green : .clear, radius: 4)
                Text("PLAY").font(.system(size: 8, weight: .bold)).opacity(0.7)
            }
            .foregroundStyle(skin.ink)

            // Compartimento de la cinta (al cambiar de canción, la cinta sale y entra otra)
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.black.opacity(0.88))
                CassetteTape(title: player.nowTitle.isEmpty ? "Sin cinta" : player.nowTitle,
                             artist: player.nowArtist, side: player.trackNumber % 2 == 0 ? "B" : "A",
                             progress: progress, playing: player.isPlaying, stripe: skin.stripe)
                    .frame(width: windowHeight * 0.86 * 1.56, height: windowHeight * 0.86)
                    .id(player.nowTitle)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                            removal: .move(edge: .top).combined(with: .opacity)))
                // Cristal
                LinearGradient(colors: [.white.opacity(0.16), .clear, .white.opacity(0.05)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .allowsHitTesting(false)
            }
            .frame(width: inner, height: windowHeight)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.black.opacity(0.6), lineWidth: 2))
            .animation(.spring(response: 0.55, dampingFraction: 0.85), value: player.nowTitle)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(player.hasTrack ? "\(player.nowTitle), \(player.nowArtist)" : "Sin canción")

            // Contador de cinta y autorreverse
            HStack(spacing: 8) {
                Text("COUNTER").font(.system(size: 8, weight: .bold)).opacity(0.7)
                TapeCounter(value: counter)
                Spacer()
                Image(systemName: player.repeatMode == .off ? "arrow.left.arrow.right" : "arrow.triangle.2.circlepath")
                    .font(.system(size: 10, weight: .bold))
                    .opacity(player.repeatMode == .off ? 0.35 : 1)
                Text(player.repeatMode == .one ? "REPEAT 1" : "AUTO REVERSE")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(player.repeatMode == .off ? 0.35 : 0.9)
            }
            .foregroundStyle(skin.ink)

            lcd

            // Teclas
            HStack(spacing: 10) {
                key("backward.fill", "REW", label: "Anterior") { player.previous() }
                key(player.isPlaying ? "pause.fill" : "play.fill", "PLAY", label: player.isPlaying ? "Pausa" : "Reproducir",
                    latched: player.isPlaying) { player.toggle() }
                key("forward.fill", "FF", label: "Siguiente") { player.next() }
                key("stop.fill", "STOP", label: "Parar") {
                    if player.isPlaying { player.toggle() }
                    player.seek(to: 0)
                }
            }

            // Volumen del iPhone
            HStack(spacing: 10) {
                Text("VOL").font(.system(size: 9, weight: .heavy)).foregroundStyle(skin.ink.opacity(0.8))
                SystemVolume(tint: UIColor(skin.stripe))
                    .frame(height: 30)
            }
        }
        .padding(18)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(LinearGradient(colors: [skin.top, skin.bottom], startPoint: .top, endPoint: .bottom))
                BrushedMetal()
                    .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .stroke(LinearGradient(colors: [.white.opacity(0.5), .black.opacity(0.4)], startPoint: .top, endPoint: .bottom),
                            lineWidth: 1.5)
            }
            .shadow(color: .black.opacity(0.6), radius: 24, y: 14)
        }
        .animation(.easeInOut(duration: 0.3), value: settings.cassetteFinish)
    }

    /// Pantalla LCD: pista, estado, tiempo, barra por segmentos (tócala o arrástrala para avanzar) e indicadores.
    private var lcd: some View {
        let total = max(player.duration, 0)
        let now = scrub ?? player.elapsed
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(player.trackCount > 0 ? String(format: "TRK %02ld/%02ld", player.trackNumber, player.trackCount) : "TRK --")
                Spacer()
                Text(!player.hasTrack ? "■ STOP" : player.isPlaying ? "▶ PLAY" : (player.isBuffering ? "… LOAD" : "❚❚ PAUSE"))
            }
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            Text(player.nowTitle.isEmpty ? "INSERTA UNA CINTA" : player.nowTitle.uppercased())
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline) {
                Text(Theme.time(now)).font(.system(size: 26, weight: .bold, design: .monospaced))
                Spacer()
                Text("-" + Theme.time(max(total - now, 0))).font(.system(size: 12, weight: .semibold, design: .monospaced))
            }
            SegmentBar(value: progress, color: CassetteSkin.lcdText)
                .frame(height: 10)
                .padding(.vertical, 6)   // más fácil de tocar
                .overlay {
                    GeometryReader { bar in
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    guard total > 0 else { return }
                                    scrub = total * Double(min(max(value.location.x / bar.size.width, 0), 1))
                                }
                                .onEnded { _ in
                                    if let target = scrub { player.seek(to: target) }
                                    scrub = nil
                                })
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Posición")
                .accessibilityValue(Theme.time(now))
                .accessibilityAdjustableAction { direction in
                    player.seek(to: min(max(player.elapsed + (direction == .increment ? 10 : -10), 0), total))
                }
            HStack(spacing: 10) {
                indicator("SHUF", on: player.shuffle)
                indicator(player.repeatMode == .one ? "RPT1" : "RPT", on: player.repeatMode != .off)
                indicator("♥", on: player.isLiked)
                Spacer()
                indicator(isYouTube ? "YT" : "TAPE", on: player.hasTrack)
            }
        }
        .foregroundStyle(CassetteSkin.lcdText)
        .shadow(color: CassetteSkin.lcdText.opacity(0.45), radius: 3)
        .padding(12)
        .background(CassetteSkin.lcdBack, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.black.opacity(0.7), lineWidth: 3))
    }


    private func indicator(_ text: String, on: Bool) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .heavy, design: .monospaced))
            .opacity(on ? 1 : 0.18)
    }

    private func key(_ symbol: String, _ caption: String, label: String, latched: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 18, weight: .bold))
                Text(caption).font(.system(size: 8, weight: .heavy)).tracking(0.5)
            }
        }
        .buttonStyle(MechanicalKey(face: skin.key, ink: skin.ink, latched: latched))
        .accessibilityLabel(label)
    }

    private var accessories: some View {
        HStack {
            Button { Theme.tap(); player.toggleLike() } label: {
                Image(systemName: player.isLiked ? "heart.fill" : "heart")
                    .font(.system(size: 21))
                    .foregroundStyle(player.isLiked ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(player.isLiked ? "Quitar Me gusta" : "Me gusta")
            Spacer()
            Button { Theme.tap(); player.toggleShuffle() } label: {
                Image(systemName: "shuffle").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.shuffle ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.secondary))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Aleatorio")
            Spacer()
            Button { Theme.tap(); player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.repeatMode == .off ? AnyShapeStyle(Theme.secondary) : AnyShapeStyle(Theme.accent))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Repetir")
            Spacer()
            Button { Theme.tap(); showSound = true } label: {
                Image(systemName: "slider.vertical.3").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.secondary).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Ecualizador")
            Spacer()
            Menu {
                Picker("Acabado", selection: $settings.cassetteFinish) {
                    ForEach(AppSettings.CassetteFinish.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Circle()
                    .fill(LinearGradient(colors: [skin.top, skin.bottom], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().stroke(Color.white.opacity(0.5), lineWidth: 1.5))
                    .frame(width: 24, height: 24)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Color del reproductor")
            Spacer()
            Button { Theme.tap(); showQueue = true } label: {
                Image(systemName: "list.bullet").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.secondary).frame(width: 44, height: 44)
            }
            .accessibilityLabel("A continuación")
        }
        .buttonStyle(Pressable())
    }
}

// MARK: - La cinta

/// Una cinta de casete dibujada: carcasa, etiqueta con la canción, ventana con las bobinas
/// (la de la izquierda se vacía y la de la derecha se llena según avanza la canción) y los ejes girando.
struct CassetteTape: View {
    let title: String
    let artist: String
    let side: String
    let progress: Double
    let playing: Bool
    let stripe: Color

    private static let tape = Color(red: 0.27, green: 0.17, blue: 0.11)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let windowCenter = CGPoint(x: w / 2, y: h * 0.43)
            let left = CGPoint(x: w * 0.31, y: windowCenter.y)
            let right = CGPoint(x: w * 0.69, y: windowCenter.y)
            let rMin = h * 0.085, rMax = h * 0.215
            let radius = { (fill: Double) in sqrt(rMin * rMin + CGFloat(fill) * (rMax * rMax - rMin * rMin)) }
            ZStack {
                // Carcasa
                RoundedRectangle(cornerRadius: h * 0.06, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.20), Color(white: 0.09)], startPoint: .top, endPoint: .bottom))
                // Fondo de la ventana y cinta enrollada
                RoundedRectangle(cornerRadius: h * 0.03)
                    .fill(Color(white: 0.04))
                    .frame(width: w * 0.62, height: h * 0.25)
                    .position(windowCenter)
                Circle().fill(Self.tape).frame(width: radius(1 - progress) * 2).position(left)
                Circle().fill(Self.tape).frame(width: radius(progress) * 2).position(right)
                // Ejes que giran
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing)) { context in
                    let angle = (context.date.timeIntervalSinceReferenceDate * 110).truncatingRemainder(dividingBy: 360)
                    ZStack {
                        ReelHub().frame(width: h * 0.15, height: h * 0.15).rotationEffect(.degrees(angle)).position(left)
                        ReelHub().frame(width: h * 0.15, height: h * 0.15).rotationEffect(.degrees(angle)).position(right)
                    }
                }
                // Etiqueta con la ventana recortada
                CassetteLabelShape(window: CGRect(x: windowCenter.x - w * 0.31, y: windowCenter.y - h * 0.125,
                                                  width: w * 0.62, height: h * 0.25),
                                   inset: CGRect(x: w * 0.05, y: h * 0.06, width: w * 0.90, height: h * 0.64))
                    .fill(Color(red: 0.96, green: 0.94, blue: 0.88), style: FillStyle(eoFill: true))
                // Rayas de color bajo la ventana
                VStack(spacing: h * 0.012) {
                    Rectangle().fill(stripe)
                    Rectangle().fill(stripe.opacity(0.55))
                }
                .frame(width: w * 0.90, height: h * 0.06)
                .position(x: w / 2, y: h * 0.62)
                // Texto escrito a mano
                HStack(spacing: w * 0.02) {
                    Text(side)
                        .font(.system(size: h * 0.09, weight: .black, design: .rounded))
                        .foregroundStyle(stripe)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title)
                            .font(.custom("Noteworthy-Bold", size: h * 0.085, relativeTo: .body))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text(artist)
                            .font(.custom("Noteworthy-Light", size: h * 0.06, relativeTo: .caption))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.42))
                    Spacer(minLength: 0)
                }
                .frame(width: w * 0.80, height: h * 0.2)
                .position(x: w / 2, y: h * 0.18)
                Text("C-60")
                    .font(.system(size: h * 0.045, weight: .bold))
                    .foregroundStyle(Color(white: 0.4))
                    .position(x: w * 0.86, y: h * 0.62)
                // Brillo del plástico de la ventana
                RoundedRectangle(cornerRadius: h * 0.03)
                    .fill(LinearGradient(colors: [.white.opacity(0.18), .clear], startPoint: .top, endPoint: .center))
                    .frame(width: w * 0.62, height: h * 0.25)
                    .position(windowCenter)
                // Parte de abajo (cabezal) y cinta a la vista
                Trapezoid()
                    .fill(Color(white: 0.16))
                    .frame(width: w * 0.66, height: h * 0.22)
                    .position(x: w / 2, y: h * 0.89)
                Rectangle().fill(Self.tape).frame(width: w * 0.5, height: max(h * 0.012, 1)).position(x: w / 2, y: h * 0.965)
                ForEach([0.36, 0.64], id: \.self) { x in
                    Circle().fill(Color.black).frame(width: h * 0.05).position(x: w * x, y: h * 0.90)
                }
                ForEach([0.45, 0.55], id: \.self) { x in
                    RoundedRectangle(cornerRadius: 1).fill(Color.black).frame(width: h * 0.04, height: h * 0.05)
                        .position(x: w * x, y: h * 0.90)
                }
                // Tornillos
                ForEach(Array([CGPoint(x: 0.04, y: 0.06), CGPoint(x: 0.96, y: 0.06), CGPoint(x: 0.04, y: 0.94),
                               CGPoint(x: 0.96, y: 0.94), CGPoint(x: 0.5, y: 0.77)].enumerated()), id: \.offset) { _, p in
                    Screw().frame(width: h * 0.045, height: h * 0.045).position(x: w * p.x, y: h * p.y)
                }
            }
        }
        .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
    }
}

/// Etiqueta con un agujero para la ventana.
struct CassetteLabelShape: Shape {
    let window: CGRect
    let inset: CGRect

    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: inset, cornerRadius: inset.height * 0.06)
        path.addPath(Path(roundedRect: window, cornerRadius: window.height * 0.12))
        return path
    }
}

struct Trapezoid: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.08, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.08, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Eje de la bobina con sus dientes.
struct ReelHub: View {
    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().fill(Color(white: 0.92))
                Circle().fill(Color(white: 0.06)).frame(width: s * 0.62)
                ForEach(0..<6, id: \.self) { i in
                    Capsule()
                        .fill(Color(white: 0.92))
                        .frame(width: s * 0.10, height: s * 0.22)
                        .offset(y: -s * 0.24)
                        .rotationEffect(.degrees(Double(i) * 60))
                }
            }
            .frame(width: s, height: s)
        }
    }
}

struct Screw: View {
    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(white: 0.75), Color(white: 0.35)], startPoint: .top, endPoint: .bottom))
            Rectangle().fill(Color(white: 0.2)).frame(height: 1).padding(.horizontal, 1)
            Rectangle().fill(Color(white: 0.2)).frame(width: 1).padding(.vertical, 1)
        }
    }
}

/// Barra de progreso por segmentos, como las pantallas LCD.
struct SegmentBar: View {
    let value: Double
    let color: Color
    var segments = 28

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<segments, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(color.opacity(Double(i) < value * Double(segments) ? 1 : 0.14))
            }
        }
    }
}

/// Contador mecánico de cinta de tres cifras.
struct TapeCounter: View {
    let value: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(String(format: "%03d", max(value, 0)).enumerated()), id: \.offset) { _, digit in
                Text(String(digit))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(width: 13, height: 18)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 2))
                    .contentTransition(.numericText())
            }
        }
        .animation(.easeOut(duration: 0.2), value: value)
        .accessibilityHidden(true)
    }
}

/// Textura de metal cepillado.
struct BrushedMetal: View {
    var body: some View {
        Canvas { context, size in
            var y: CGFloat = 0
            var n = 0
            while y < size.height {
                let alpha = 0.025 + 0.03 * abs(sin(Double(n) * 1.7))
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.6)), with: .color(.white.opacity(alpha)))
                y += 1.6
                n += 1
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Tecla mecánica: baja al pulsarla. `latched` = se queda hundida (el PLAY mientras suena).
struct MechanicalKey: ButtonStyle {
    let face: Color
    let ink: Color
    var latched = false

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed || latched
        return ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.black.opacity(0.5))
                .offset(y: 5)
            configuration.label
                .foregroundStyle(ink.opacity(down ? 0.75 : 1))
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinearGradient(colors: [face.opacity(0.85), face], startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(Color.white.opacity(down ? 0.12 : 0.3), lineWidth: 1))
                        .brightness(down ? -0.06 : 0)
                }
                .offset(y: down ? 4 : 0)
        }
        .padding(.bottom, 5)
        .animation(.easeOut(duration: 0.08), value: down)
    }
}

/// Volumen del iPhone (el control del sistema; también deja elegir altavoz o AirPlay).
struct SystemVolume: UIViewRepresentable {
    var tint: UIColor

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.tintColor = tint
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {
        view.tintColor = tint
    }
}
