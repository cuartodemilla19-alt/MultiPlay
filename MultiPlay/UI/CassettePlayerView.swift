import MediaPlayer
import QuartzCore
import SwiftUI

// MARK: - Vibraciones

/// Respuestas hápticas del reproductor de casete: cada tecla «suena» al tacto.
enum Haptics {
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let selection = UISelectionFeedbackGenerator()

    static func prepare() { rigid.prepare(); heavy.prepare(); selection.prepare() }
    /// Tecla que baja.
    static func keyDown() { rigid.impactOccurred(intensity: 0.95); rigid.prepare() }
    /// Tecla que sube.
    static func keyUp() { light.impactOccurred(intensity: 0.45) }
    /// PLAY que se engancha abajo / cinta que entra.
    static func latch() { heavy.impactOccurred(intensity: 1); heavy.prepare() }
    /// Botón pequeño.
    static func button() { rigid.impactOccurred(intensity: 0.6); rigid.prepare() }
    /// Cada segmento de la barra, cada paso al bobinar.
    static func tick() { selection.selectionChanged(); selection.prepare() }
    static func wind() { soft.impactOccurred(intensity: 0.55) }
    /// Puerta que se abre (expulsar).
    static func eject() {
        heavy.impactOccurred(intensity: 0.8)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { rigid.impactOccurred(intensity: 0.5) }
    }
}

// MARK: - Motor de las bobinas

/// Hace girar las bobinas como en un casete de verdad: la cinta avanza a velocidad constante, así que
/// la bobina pequeña gira más deprisa que la grande; el motor arranca y frena poco a poco, y al
/// bobinar (FF / REW) va mucho más rápido.
final class ReelMotor: ObservableObject {
    struct Angles: Equatable { var left = 0.0, right = 0.0 }

    @Published private(set) var angles = Angles()
    var playing = false { didSet { wake() } }
    /// +1 avance rápido, −1 rebobinado, 0 nada.
    var winding = 0.0 { didSet { wake() } }
    /// Cuánto se ha escuchado (0…1): reparte la cinta entre las dos bobinas.
    var progress = 0.0

    /// Radios en «unidades de bobina»: eje vacío y bobina llena.
    static let hub = 0.4, full = 1.0
    /// Velocidad de la cinta al reproducir (≈ 1 vuelta por segundo con la bobina vacía).
    static let playSpeed = hub * 2 * Double.pi * 1.0

    private var speed = 0.0
    private var last: CFTimeInterval = 0
    private var link: CADisplayLink?

    static func radii(_ progress: Double) -> (left: Double, right: Double) {
        let p = min(max(progress, 0), 1)
        let span = full * full - hub * hub
        return (sqrt(hub * hub + (1 - p) * span), sqrt(hub * hub + p * span))
    }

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

    private func wake() {
        last = 0
        link?.isPaused = false
    }

    fileprivate func step(_ link: CADisplayLink) {
        let dt = last == 0 ? 1.0 / 60 : min(link.timestamp - last, 0.1)
        last = link.timestamp
        let target = (playing ? Self.playSpeed : 0) + winding * Self.playSpeed * 10
        let lag = winding != 0 ? 0.30 : 0.14          // el motor tarda un poco en arrancar y en parar
        speed += (target - speed) * min(1, dt / lag)
        if target == 0 && abs(speed) < 0.002 {
            speed = 0
            link.isPaused = true                      // parado: no gasta batería
            return
        }
        let r = Self.radii(progress)
        let toDegrees = 180 / Double.pi
        var next = angles
        next.left = (next.left + speed / r.left * dt * toDegrees).truncatingRemainder(dividingBy: 360)
        next.right = (next.right + speed / r.right * dt * toDegrees).truncatingRemainder(dividingBy: 360)
        angles = next
    }

    /// CADisplayLink retiene a su destino: este intermediario evita que el motor no se libere nunca.
    private final class Ticker: NSObject {
        weak var motor: ReelMotor?
        init(_ motor: ReelMotor) { self.motor = motor }
        @objc func step(_ link: CADisplayLink) {
            guard let motor else { link.invalidate(); return }
            motor.step(link)
        }
    }
}

// MARK: - Acabados

/// Colores de cada acabado del reproductor de casete.
struct CassetteSkin {
    var top: Color
    var bottom: Color
    var ink: Color
    var panel: Color
    var keyFace: Color
    var keyInk: Color
    var stripe: Color
    /// Pantalla LCD: texto (con su brillo) y fondo.
    var lcdText = CassetteSkin.amber
    var lcdBack = Color(red: 0.06, green: 0.07, blue: 0.05)
    /// Color de PLAY hundido y de los botones pequeños encendidos.
    var playLit = Color(red: 0.98, green: 0.62, blue: 0.10)
    /// Filo de la carcasa y de la ventana de la cinta.
    var edge = Color.white.opacity(0.35)
    /// Negro puro para pantallas OLED: sin metal ni brillos (los píxeles negros quedan apagados).
    var oled = false

    static let amber = Color(red: 1.0, green: 0.74, blue: 0.28)

    /// Carcasa negro puro con un color de contraste en logotipo, pantalla, filos y lo que está encendido
    /// (las teclas apagadas van en gris claro, para que se distinga qué está activo).
    private static func blackBody(_ accent: Color, lit: Color) -> CassetteSkin {
        CassetteSkin(top: .black, bottom: .black, ink: accent, panel: Color(white: 0.03),
                     keyFace: Color(white: 0.075), keyInk: Color(white: 0.82), stripe: accent,
                     lcdText: accent, lcdBack: .black, playLit: lit, edge: accent.opacity(0.55), oled: true)
    }

    init(top: Color, bottom: Color, ink: Color, panel: Color, keyFace: Color, keyInk: Color, stripe: Color,
         lcdText: Color = CassetteSkin.amber, lcdBack: Color = Color(red: 0.06, green: 0.07, blue: 0.05),
         playLit: Color = Color(red: 0.98, green: 0.62, blue: 0.10), edge: Color = Color.white.opacity(0.35), oled: Bool = false) {
        self.top = top; self.bottom = bottom; self.ink = ink; self.panel = panel
        self.keyFace = keyFace; self.keyInk = keyInk; self.stripe = stripe
        self.lcdText = lcdText; self.lcdBack = lcdBack; self.playLit = playLit; self.edge = edge; self.oled = oled
    }

    init(_ finish: AppSettings.CassetteFinish) {
        switch finish {
        case .oledRed:
            self = .blackBody(Color(red: 1.0, green: 0.20, blue: 0.20), lit: Color(red: 1.0, green: 0.16, blue: 0.18))
            return
        case .oledNeon:
            self = .blackBody(Color(red: 0.30, green: 0.90, blue: 1.0), lit: Color(red: 1.0, green: 0.25, blue: 0.75))
            stripe = Color(red: 1.0, green: 0.25, blue: 0.75)
            return
        case .oledGreen:
            self = .blackBody(Color(red: 0.30, green: 1.0, blue: 0.45), lit: Color(red: 0.30, green: 1.0, blue: 0.45))
            return
        case .oledGold:
            self = .blackBody(Color(red: 1.0, green: 0.78, blue: 0.35), lit: Color(red: 1.0, green: 0.70, blue: 0.20))
            return
        case .sunset:
            top = Color(red: 0.98, green: 0.55, blue: 0.25); bottom = Color(red: 0.45, green: 0.15, blue: 0.45)
            ink = Color(red: 0.30, green: 0.06, blue: 0.22); panel = Color(red: 0.28, green: 0.09, blue: 0.28)
            keyFace = Color(red: 1.0, green: 0.89, blue: 0.76); keyInk = Color(red: 0.42, green: 0.12, blue: 0.30)
            stripe = Color(red: 1.0, green: 0.85, blue: 0.30)
            playLit = Color(red: 1.0, green: 0.36, blue: 0.45)
            lcdText = Color(red: 1.0, green: 0.62, blue: 0.70)
            return
        case .mint:
            top = Color(red: 0.72, green: 0.94, blue: 0.85); bottom = Color(red: 0.42, green: 0.76, blue: 0.66)
            ink = Color(red: 0.06, green: 0.28, blue: 0.25); panel = Color(white: 0.96)
            keyFace = Color(red: 1.0, green: 0.48, blue: 0.42); keyInk = .white
            stripe = Color(red: 1.0, green: 0.48, blue: 0.42)
            playLit = Color(red: 1.0, green: 0.84, blue: 0.30)
            lcdText = Color(red: 0.50, green: 1.0, blue: 0.82)
            return
        case .champagne:
            top = Color(red: 0.93, green: 0.85, blue: 0.68); bottom = Color(red: 0.68, green: 0.56, blue: 0.38)
            ink = Color(red: 0.24, green: 0.17, blue: 0.07); panel = Color(red: 0.33, green: 0.26, blue: 0.16)
            keyFace = Color(red: 0.97, green: 0.93, blue: 0.85); keyInk = Color(red: 0.30, green: 0.22, blue: 0.10)
            stripe = Color(white: 0.12)
            return
        default:
            break
        }
        switch finish {
        case .silver:
            top = Color(red: 0.84, green: 0.85, blue: 0.87); bottom = Color(red: 0.62, green: 0.63, blue: 0.66)
            ink = Color(white: 0.15); panel = Color(white: 0.74); keyFace = Color(white: 0.93); keyInk = Color(white: 0.2)
            stripe = Color(red: 0.95, green: 0.45, blue: 0.15)
        case .graphite:
            top = Color(white: 0.25); bottom = Color(white: 0.10)
            ink = Color(white: 0.86); panel = Color(white: 0.17); keyFace = Color(white: 0.30); keyInk = Color(white: 0.9)
            stripe = Color(red: 1.0, green: 0.70, blue: 0.20)
        case .blue:
            top = Color(red: 0.20, green: 0.45, blue: 0.75); bottom = Color(red: 0.08, green: 0.22, blue: 0.47)
            ink = .white; panel = Color(red: 0.80, green: 0.85, blue: 0.90); keyFace = Color(white: 0.94); keyInk = Color(white: 0.2)
            stripe = Color(red: 1.0, green: 0.80, blue: 0.25)
        case .red:
            top = Color(red: 0.80, green: 0.17, blue: 0.17); bottom = Color(red: 0.46, green: 0.06, blue: 0.08)
            ink = .white; panel = Color(white: 0.16); keyFace = Color(white: 0.24); keyInk = .white
            stripe = Color(white: 0.95)
        case .pink:
            top = Color(red: 0.93, green: 0.22, blue: 0.55); bottom = Color(red: 0.66, green: 0.08, blue: 0.36)
            ink = .white; panel = Color(white: 0.93); keyFace = Color(red: 0.35, green: 0.42, blue: 0.95); keyInk = .white
            stripe = Color(red: 0.25, green: 0.85, blue: 0.95)
        default:
            fatalError("acabado sin colores")
        }
    }
}

// MARK: - El reproductor

/// Reproductor retro tipo walkman a pantalla completa: la cinta gira mientras suena (y se bobina de
/// verdad con FF / REW mantenidos), pantalla LCD con los datos de la canción, teclas mecánicas en el
/// lateral (PLAY se queda hundido) y vibración en todos los controles.
struct CassettePlayerView<P: PlayerControls>: View {
    @ObservedObject var player: P
    @ObservedObject private var settings = AppSettings.shared
    @StateObject private var motor = ReelMotor()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.switchPlayerStyle) private var switchStyle
    @State private var scrub: Double?
    @State private var lastSegment = -1
    @State private var showQueue = false
    @State private var showSound = false
    @State private var ejecting = false
    @State private var showKaraoke = false
    @State private var pull: CGFloat = 0

    private var skin: CassetteSkin { CassetteSkin(settings.cassetteFinish) }
    private var isYouTube: Bool { player is YouTubePlayer }
    private var progress: Double {
        guard player.duration > 0 else { return 0 }
        let value = (scrub ?? player.elapsed) / player.duration
        return value.isFinite ? min(max(value, 0), 1) : 0
    }
    private var counter: Int {
        let seconds = scrub ?? player.elapsed
        return seconds.isFinite ? Int(max(seconds, 0)) % 1000 : 0
    }

    var body: some View {
        GeometryReader { geo in
            if geo.size.width > geo.size.height {
                landscape(geo.size)
            } else {
                portrait(geo.size)
            }
        }
        .background { DeviceBody(skin: skin) }
        .allowsLandscape()
        .offset(y: pull)
        .sheet(isPresented: $showQueue) { QueueView(player: player) }
        .sheet(isPresented: $showSound) { EqualizerView(forYouTube: isYouTube) }
        .fullScreenCover(isPresented: $showKaraoke) { KaraokeView() }
        .preferredColorScheme(.dark)
        .onAppear {
            Haptics.prepare()
            motor.progress = progress
            motor.playing = player.isPlaying
            motor.start()
        }
        .onDisappear { motor.stop() }
        .onChange(of: player.isPlaying) { playing in motor.playing = playing }
        .onChange(of: progress) { value in motor.progress = value }
        .onChange(of: player.nowTitle) { _ in Haptics.latch() }   // entra otra cinta
    }

    /// De pie, como un walkman de verdad: la ventana con la cinta ocupa casi todo el aparato, las
    /// teclas grandes salen por el canto derecho y abajo van la pantalla y los botones pequeños.
    private func portrait(_ size: CGSize) -> some View {
        let keysWidth: CGFloat = min(64, size.width * 0.16)
        return VStack(spacing: 8) {
            header(compact: false).padding(.horizontal, 12)
            GeometryReader { area in
                HStack(spacing: 8) {
                    door(width: max(area.size.width - keysWidth - 16, 120), height: area.size.height, upright: true)
                    edgeKeys(vertical: true, thickness: keysWidth, length: area.size.height)
                }
                .padding(.leading, 8)
            }
            lcd.padding(.horizontal, 10)
            smallButtons().padding(.horizontal, 12)
        }
        .padding(.top, 2)
        .padding(.bottom, 4)
        .frame(width: size.width, height: size.height, alignment: .top)
    }

    /// De costado, como un walkman tumbado: las teclas pasan al canto de arriba, la cinta acostada
    /// ocupa casi todo y a la derecha van la pantalla y los botones pequeños.
    private func landscape(_ size: CGSize) -> some View {
        let panelWidth = min(max(size.width * 0.30, 220), 260)
        let keysHeight: CGFloat = min(58, size.height * 0.16)
        return HStack(spacing: 10) {
            VStack(spacing: 6) {
                GeometryReader { row in
                    edgeKeys(vertical: false, thickness: keysHeight, length: row.size.width)
                }
                .frame(height: keysHeight)
                GeometryReader { area in
                    door(width: area.size.width, height: area.size.height, upright: false)
                }
            }
            VStack(spacing: 8) {
                header(compact: true)
                lcd
                Spacer(minLength: 0)
                smallButtons(twoRows: true).padding(.horizontal, 6)
            }
            .frame(width: panelWidth)
            .padding(.vertical, 6)
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .padding(.bottom, 4)
        .frame(width: size.width, height: size.height, alignment: .top)
    }

    // MARK: Cabecera

    private func header(compact: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button { Haptics.button(); dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(skin.ink)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.black.opacity(0.18)))
                    .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
            }
            .accessibilityLabel("Cerrar")
            VStack(alignment: .leading, spacing: 0) {
                Text("PRISMA")
                    .font(.system(size: compact ? 20 : 24, weight: .black, design: .rounded)).italic()
                    .tracking(2)
                    .foregroundStyle(skin.ink)
                    .shadow(color: .white.opacity(0.35), radius: 0, x: 0, y: 1)
                    .shadow(color: .black.opacity(0.35), radius: 0, x: 0, y: -1)
                Text(compact ? "STEREO · AUTO REVERSE" : "STEREO CASSETTE PLAYER · AUTO REVERSE")
                    .font(.system(size: 7, weight: .bold)).tracking(1)
                    .foregroundStyle(skin.ink.opacity(0.7))
            }
            Spacer()
            VStack(spacing: 3) {
                Circle()
                    .fill(player.isPlaying ? Color.green : Color(white: 0.25))
                    .frame(width: 8, height: 8)
                    .shadow(color: player.isPlaying ? .green : .clear, radius: 5)
                Text("BATT").font(.system(size: 7, weight: .heavy)).foregroundStyle(skin.ink.opacity(0.7))
            }
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        // Desliza la cabecera hacia abajo para cerrar.
        .gesture(DragGesture(minimumDistance: 12)
            .onChanged { value in pull = max(value.translation.height, 0) * 0.6 }
            .onEnded { value in
                if value.translation.height > 110 { Haptics.button(); dismiss() }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { pull = 0 }
            })
    }

    // MARK: Compartimento de la cinta

    private func door(width: CGFloat, height: CGFloat, upright: Bool) -> some View {
        // Marco fino: la cinta ocupa casi toda la ventana (abajo queda sitio para el rótulo EJECT).
        let inner = CGSize(width: max(width - 14, 60), height: max(height - 30, 60))
        // De pie, la cinta va en vertical (su lado largo ocupa el alto de la ventana); de costado, acostada.
        let long = upright ? min(inner.height, inner.width * 1.58) : min(inner.width, inner.height * 1.58)
        let short = long / 1.58
        return ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: skin.oled ? [.black, .black] : [Color(white: 0.02), Color(white: 0.10)],
                                     startPoint: .top, endPoint: .bottom))
            CassetteTape(title: player.nowTitle.isEmpty ? "Sin cinta" : player.nowTitle,
                         artist: player.nowArtist,
                         side: player.trackNumber % 2 == 0 ? "B" : "A",
                         progress: progress, stripe: skin.stripe, motor: motor)
                .frame(width: long, height: short)
                .rotationEffect(.degrees(upright ? -90 : 0))
                .frame(width: upright ? short : long, height: upright ? long : short)
                .offset(y: ejecting ? -height * 0.07 : 0)
                .id(player.nowTitle)
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                        removal: .move(edge: .top).combined(with: .opacity)))
            // Cristal ahumado con reflejos
            ZStack {
                LinearGradient(colors: [.white.opacity(0.13), .clear, .clear, .white.opacity(0.05)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                LinearGradient(colors: [.clear, .white.opacity(0.10), .clear],
                               startPoint: UnitPoint(x: 0.1, y: 0), endPoint: UnitPoint(x: 0.5, y: 0.35))
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .allowsHitTesting(false)
            VStack {
                Spacer()
                Text(ejecting ? "▲ OPEN" : "◀ STOP / EJECT")
                    .font(.system(size: 8, weight: .heavy)).tracking(1)
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(.bottom, 8)
            }
            ForEach(0..<4, id: \.self) { corner in
                Screw().frame(width: 8, height: 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: Alignment(horizontal: corner % 2 == 0 ? .leading : .trailing,
                                                vertical: corner < 2 ? .top : .bottom))
                    .padding(7)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(LinearGradient(colors: [.black.opacity(0.7), skin.edge], startPoint: .top, endPoint: .bottom),
                    lineWidth: skin.oled ? 1.5 : 3))
        .rotation3DEffect(.degrees(ejecting ? 16 : 0), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.5)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: player.nowTitle)
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: ejecting)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(player.hasTrack ? "Cinta: \(player.nowTitle), \(player.nowArtist)" : "Sin cinta")
    }

    // MARK: Teclas del canto

    /// Las cuatro teclas grandes, en el canto del aparato: a la derecha de pie (en columna) o arriba de
    /// costado (en fila). El panel sale por el borde de la pantalla, como si fuera el lateral del walkman.
    private func edgeKeys(vertical: Bool, thickness: CGFloat, length: CGFloat) -> some View {
        let spacing: CGFloat = 8
        let keyHeight = vertical ? max((length - 16 - 3 * spacing) / 4, 34) : max(thickness - 10, 30)
        let layout = vertical ? AnyLayout(VStackLayout(spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))
        return layout {
            SideKey(face: player.isPlaying ? skin.playLit : skin.keyFace, ink: player.isPlaying ? .black : skin.keyInk,
                    latched: player.isPlaying, height: keyHeight, label: player.isPlaying ? "Pausa" : "Reproducir",
                    onTap: {
                        let willPlay = !player.isPlaying
                        player.toggle()
                        if willPlay { Haptics.latch() }
                    }) {
                keyLabel(player.isPlaying ? "pause.fill" : "play.fill", "PLAY")
            }
            SideKey(face: skin.keyFace, ink: skin.keyInk, height: keyHeight, label: "Siguiente. Mantén para avanzar",
                    onTap: { player.next() },
                    onHoldStep: { wind(+1) }, onHoldEnd: { motor.winding = 0 }) {
                keyLabel("forward.fill", "FF")
            }
            SideKey(face: skin.keyFace, ink: skin.keyInk, height: keyHeight, label: "Anterior. Mantén para rebobinar",
                    onTap: { player.previous() },
                    onHoldStep: { wind(-1) }, onHoldEnd: { motor.winding = 0 }) {
                keyLabel("backward.fill", "REW")
            }
            SideKey(face: skin.keyFace, ink: skin.keyInk, height: keyHeight, label: player.isPlaying ? "Parar" : "Expulsar",
                    onTap: stopOrEject) {
                keyLabel(player.isPlaying ? "stop.fill" : "eject.fill", player.isPlaying ? "STOP" : "EJECT")
            }
        }
        .padding(vertical ? .vertical : .horizontal, 8)
        .padding(vertical ? .leading : .top, 6)
        .padding(vertical ? .trailing : .bottom, 4)
        .frame(width: vertical ? thickness : length, height: vertical ? length : thickness)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [skin.panel.opacity(0.95), skin.panel.opacity(0.75)],
                                     startPoint: vertical ? .leading : .bottom, endPoint: vertical ? .trailing : .top))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.black.opacity(0.35), lineWidth: 1.5))
                .shadow(color: .black.opacity(0.35), radius: 6, x: vertical ? -2 : 0, y: 3)
                // Se mete por el borde de la pantalla: solo se ven las esquinas de dentro.
                .padding(vertical ? .trailing : .top, -40)
        }
    }

    private func keyLabel(_ symbol: String, _ caption: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 20, weight: .heavy))
            Text(caption).font(.system(size: 8, weight: .heavy)).tracking(0.8)
        }
    }

    /// Bobinar: la cinta corre deprisa y la canción avanza o retrocede a saltos.
    private func wind(_ direction: Double) {
        if motor.winding != direction {
            motor.winding = direction
            Haptics.wind()
        }
        let total = player.duration
        guard total > 0 else { return }
        let target = min(max(player.elapsed + direction * 6, 0), max(total - 1, 0))
        player.seek(to: target)
        Haptics.tick()
    }

    private func stopOrEject() {
        if player.isPlaying {
            player.toggle()
            player.seek(to: 0)
        } else {
            // Con la cinta parada, EJECT abre la puerta y deja elegir otra cinta (la cola).
            Haptics.eject()
            ejecting = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                ejecting = false
                showQueue = true
            }
        }
    }

    // MARK: Pantalla LCD (los datos de la canción)

    private var lcd: some View {
        let total = max(player.duration, 0)
        let now = scrub ?? player.elapsed
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Text(player.trackCount > 0 ? String(format: "TRK %02ld/%02ld", player.trackNumber, player.trackCount) : "TRK --")
                Text(isYouTube ? "UNL" : "TAPE").opacity(player.hasTrack ? 1 : 0.2)
                Spacer(minLength: 4)
                indicator("SHUF", on: player.shuffle)
                indicator(player.repeatMode == .one ? "RPT1" : "RPT", on: player.repeatMode != .off)
                indicator("♥", on: player.isLiked)
                Text(motor.winding > 0 ? "▶▶ FF" : motor.winding < 0 ? "◀◀ REW"
                     : !player.hasTrack ? "■ STOP" : player.isPlaying ? "▶ PLAY" : (player.isBuffering ? "… LOAD" : "❚❚ PAUSE"))
            }
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Marquee(text: player.nowTitle.isEmpty ? "INSERTA UNA CINTA" : player.nowTitle.uppercased(),
                    font: .system(size: 16, weight: .bold, design: .monospaced), active: player.isPlaying)
                .frame(height: 20)
            Text(player.nowArtist.isEmpty ? " " : player.nowArtist.uppercased())
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .opacity(0.8)
            HStack(alignment: .center, spacing: 8) {
                Text(Theme.time(now)).font(.system(size: 20, weight: .bold, design: .monospaced))
                LevelMeter(active: player.isPlaying, color: skin.lcdText)
                    .frame(height: 16)
                Text("-" + Theme.time(max(total - now, 0))).font(.system(size: 11, weight: .semibold, design: .monospaced))
                TapeCounter(value: counter, ink: skin.oled ? skin.lcdText : .white)
            }
            SegmentBar(value: progress, color: skin.lcdText)
                .frame(height: 8)
                .padding(.vertical, 4)
                .overlay {
                    GeometryReader { bar in
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    guard total > 0 else { return }
                                    let fraction = Double(min(max(value.location.x / max(bar.size.width, 1), 0), 1))
                                    scrub = total * fraction
                                    let segment = Int(fraction * 28)
                                    if segment != lastSegment { lastSegment = segment; Haptics.tick() }
                                }
                                .onEnded { _ in
                                    if let target = scrub { player.seek(to: target); Haptics.button() }
                                    scrub = nil
                                    lastSegment = -1
                                })
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Posición")
                .accessibilityValue(Theme.time(now))
                .accessibilityAdjustableAction { direction in
                    player.seek(to: min(max(player.elapsed + (direction == .increment ? 10 : -10), 0), total))
                }
            // Volumen en la propia pantalla (el del iPhone; también deja elegir altavoz o AirPlay).
            HStack(spacing: 8) {
                Text("VOL").font(.system(size: 9, weight: .heavy, design: .monospaced)).opacity(0.7)
                SystemVolume(tint: UIColor(skin.lcdText))
                    .frame(height: 22)
                    .accessibilityLabel("Volumen")
            }
        }
        .foregroundStyle(skin.lcdText)
        .shadow(color: skin.lcdText.opacity(0.45), radius: 3)
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(skin.lcdBack)
                .overlay(LinearGradient(colors: [.white.opacity(0.06), .clear], startPoint: .top, endPoint: .center)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)))
        }
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(LinearGradient(colors: [.black.opacity(0.8), .white.opacity(0.3)], startPoint: .top, endPoint: .bottom), lineWidth: 3))
    }

    private func indicator(_ text: String, on: Bool) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .heavy, design: .monospaced))
            .opacity(on ? 1 : 0.16)
    }

    // MARK: Botones pequeños

    /// En una fila (de pie) o en dos (de costado, en la columna de la derecha).
    private func smallButtons(twoRows: Bool = false) -> some View {
        Group {
            if twoRows {
                VStack(spacing: 8) {
                    HStack { likeKey; Spacer(); shuffleKey; Spacer(); repeatKey }
                    HStack {
                        soundKey; Spacer()
                        if isYouTube { karaokeKey; Spacer() }
                        finishMenu; Spacer(); queueKey
                    }
                }
            } else {
                HStack {
                    likeKey; Spacer(); shuffleKey; Spacer(); repeatKey; Spacer()
                    soundKey; Spacer()
                    if isYouTube { karaokeKey; Spacer() }
                    finishMenu; Spacer(); queueKey
                }
            }
        }
        .onChange(of: settings.cassetteFinish) { _ in Haptics.latch() }
    }

    private var likeKey: some View {
        RoundKey(symbol: player.isLiked ? "heart.fill" : "heart", on: player.isLiked, skin: skin,
                 label: player.isLiked ? "Quitar Me gusta" : "Me gusta") { player.toggleLike() }
    }

    private var shuffleKey: some View {
        RoundKey(symbol: "shuffle", on: player.shuffle, skin: skin, label: "Aleatorio") { player.toggleShuffle() }
    }

    private var repeatKey: some View {
        RoundKey(symbol: player.repeatMode == .one ? "repeat.1" : "repeat", on: player.repeatMode != .off, skin: skin,
                 label: "Repetir") { player.cycleRepeat() }
    }

    private var soundKey: some View {
        RoundKey(symbol: "slider.vertical.3", on: false, skin: skin, label: "Ecualizador") { showSound = true }
    }

    private var queueKey: some View {
        RoundKey(symbol: "list.bullet", on: false, skin: skin, label: "A continuación") { showQueue = true }
    }

    private var karaokeKey: some View {
        RoundKey(symbol: "music.mic", on: false, skin: skin, label: "Karaoke") { showKaraoke = true }
    }

    private var finishMenu: some View {
            Menu {
                Picker("Acabado", selection: $settings.cassetteFinish) {
                    ForEach(AppSettings.CassetteFinish.allCases) { Text($0.title).tag($0) }
                }
                ForEach(AppSettings.PlayerStyle.allCases.filter { $0 != .cassette }) { style in
                    Button { switchStyle(style) } label: { Label(style.title, systemImage: style.icon) }
                }
            } label: {
                Circle()
                    .fill(LinearGradient(colors: [skin.top, skin.bottom], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().stroke(Color.white.opacity(0.6), lineWidth: 2))
                    .frame(width: 26, height: 26)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.black.opacity(0.2)))
            }
            .simultaneousGesture(TapGesture().onEnded { Haptics.button() })
            .accessibilityLabel("Color y vista")
    }
}

// MARK: - Piezas

/// Tecla grande del lateral. Baja al pulsarla (con vibración al bajar y al subir); si se mantiene
/// pulsada y tiene `onHoldStep`, repite (bobinar).
struct SideKey<Content: View>: View {
    let face: Color
    let ink: Color
    var latched = false
    let height: CGFloat
    let label: String
    let onTap: () -> Void
    var onHoldStep: (() -> Void)?
    var onHoldEnd: (() -> Void)?
    let content: () -> Content

    @State private var pressed = false
    @State private var holding = false
    @State private var holdTask: Task<Void, Never>?

    init(face: Color, ink: Color, latched: Bool = false, height: CGFloat, label: String, onTap: @escaping () -> Void,
         onHoldStep: (() -> Void)? = nil, onHoldEnd: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.face = face
        self.ink = ink
        self.latched = latched
        self.height = height
        self.label = label
        self.onTap = onTap
        self.onHoldStep = onHoldStep
        self.onHoldEnd = onHoldEnd
        self.content = content
    }

    var body: some View {
        let down = pressed || latched
        let depth: CGFloat = 6
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.black.opacity(0.45))
                .offset(y: depth)
            content()
                .foregroundStyle(ink.opacity(down ? 0.8 : 1))
                .frame(maxWidth: .infinity)
                .frame(height: max(height - depth, 30))
                .background {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(LinearGradient(colors: [face.opacity(0.88), face], startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(LinearGradient(colors: [.white.opacity(down ? 0.15 : 0.55), .black.opacity(0.25)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 1.2))
                        .brightness(down ? -0.07 : 0)
                }
                .offset(y: down ? depth - 1 : 0)
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.07), value: down)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard !pressed else { return }
                pressed = true
                Haptics.keyDown()
                if let step = onHoldStep {
                    holdTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 380_000_000)
                        guard !Task.isCancelled else { return }
                        holding = true
                        while !Task.isCancelled {
                            step()
                            try? await Task.sleep(nanoseconds: 220_000_000)
                        }
                    }
                }
            }
            .onEnded { _ in
                pressed = false
                holdTask?.cancel()
                holdTask = nil
                if holding {
                    holding = false
                    onHoldEnd?()
                } else {
                    onTap()
                }
                Haptics.keyUp()
            })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
    }
}

/// Botón redondo pequeño (Me gusta, aleatorio, repetir…), con vibración.
struct RoundKey: View {
    let symbol: String
    let on: Bool
    let skin: CassetteSkin
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.button()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(on ? skin.playLit : skin.keyInk)
                .frame(width: 44, height: 44)
                .background(Circle().fill(LinearGradient(colors: [skin.keyFace.opacity(0.9), skin.keyFace],
                                                         startPoint: .top, endPoint: .bottom)))
                .overlay(Circle().stroke(Color.black.opacity(0.3), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 0, x: 0, y: 3)
        }
        .buttonStyle(Pressable())
        .accessibilityLabel(label)
    }
}

/// El cuerpo del aparato: ocupa toda la pantalla, con metal cepillado y brillo en los bordes.
struct DeviceBody: View {
    let skin: CassetteSkin

    var body: some View {
        ZStack {
            if skin.oled {
                // Negro puro: en una pantalla OLED esos píxeles quedan apagados. Solo un filo fino de color.
                Color.black
                RoundedRectangle(cornerRadius: 48, style: .continuous)
                    .stroke(skin.edge, lineWidth: 1.5)
                    .padding(2)
            } else {
                LinearGradient(colors: [skin.top, skin.bottom], startPoint: .top, endPoint: .bottom)
                BrushedMetal()
                // Brillo de una luz desde arriba a la izquierda
                RadialGradient(colors: [.white.opacity(0.18), .clear], center: UnitPoint(x: 0.15, y: 0.05),
                               startRadius: 10, endRadius: 520)
                // Bisel de la carcasa
                RoundedRectangle(cornerRadius: 48, style: .continuous)
                    .stroke(LinearGradient(colors: [.white.opacity(0.45), .black.opacity(0.5)], startPoint: .top, endPoint: .bottom),
                            lineWidth: 3)
                    .padding(2)
            }
        }
        .ignoresSafeArea()
    }
}

/// Texto que se desplaza en la pantalla LCD cuando no cabe (se para en pausa).
struct Marquee: View {
    let text: String
    let font: Font
    let active: Bool
    @State private var textWidth: CGFloat = 0

    init(text: String, font: Font, active: Bool) {
        self.text = text
        self.font = font
        self.active = active
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            if textWidth <= width {
                Text(text).font(font).lineLimit(1).frame(width: width, alignment: .leading)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { context in
                    let gap: CGFloat = 48
                    let cycle = Double(textWidth + gap)
                    let x = -CGFloat((context.date.timeIntervalSinceReferenceDate * 30).truncatingRemainder(dividingBy: cycle))
                    HStack(spacing: gap) {
                        Text(text)
                        Text(text)
                    }
                    .font(font)
                    .fixedSize()
                    .offset(x: x)
                    .frame(width: width, alignment: .leading)
                    .clipped()
                }
            }
        }
        .background {
            Text(text).font(font).fixedSize().hidden()
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: TextWidthKey.self, value: proxy.size.width)
                })
        }
        .onPreferenceChange(TextWidthKey.self) { textWidth = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

private struct TextWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Vúmetro de la pantalla (canales L y R).
struct LevelMeter: View {
    let active: Bool
    var color: Color = CassetteSkin.amber
    let segments = 12

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            VStack(spacing: 3) {
                row(level(t, channel: 0))
                row(level(t, channel: 1))
            }
        }
        .accessibilityHidden(true)
    }

    private func level(_ t: Double, channel: Double) -> Double {
        guard active else { return 0 }
        let beat = abs(sin(t * 2.1 + channel)) * 0.35
        let wobble = sin(t * 7.3 + channel * 1.7) * sin(t * 3.7 + channel * 2.3) * 0.25
        let seed = Int(t * 15) &* 2_654_435_761 &+ Int(channel * 97)
        let jitter = Double(seed & 255) / 255 * 0.18
        return min(max(0.38 + beat + wobble + jitter, 0), 1)
    }

    private func row(_ level: Double) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<segments, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i >= segments - 2 ? Color.red : color)
                    .opacity(Double(i) < level * Double(segments) ? 1 : 0.12)
            }
        }
    }
}

// MARK: - La cinta

/// Una cinta de casete dibujada (en horizontal; el reproductor la pone de pie): carcasa, etiqueta
/// escrita a mano, ventana con las bobinas (la de la izquierda se vacía y la de la derecha se llena
/// según avanza la canción), los ejes girando y la cinta que pasa por los rodillos.
struct CassetteTape: View {
    let title: String
    let artist: String
    let side: String
    let progress: Double
    let stripe: Color
    let motor: ReelMotor

    static let tape = Color(red: 0.25, green: 0.15, blue: 0.10)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let reelY = h * 0.43
            let left = CGPoint(x: w * 0.31, y: reelY)
            let right = CGPoint(x: w * 0.69, y: reelY)
            let unit = h * 0.225                                   // radio de bobina llena
            let radii = ReelMotor.radii(progress)
            let rLeft = unit * CGFloat(radii.left)
            let rRight = unit * CGFloat(radii.right)
            let window = CGRect(x: w * 0.18, y: reelY - h * 0.135, width: w * 0.64, height: h * 0.27)
            ZStack {
                // Carcasa de plástico ahumado
                RoundedRectangle(cornerRadius: h * 0.06, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.22), Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: h * 0.03)
                    .fill(Color(white: 0.03))
                    .frame(width: window.width, height: window.height)
                    .position(x: window.midX, y: window.midY)
                // Cinta que baja a los rodillos y pasa por el cabezal
                TapePath(left: left, right: right, rLeft: rLeft, rRight: rRight, size: geo.size)
                    .stroke(Self.tape, lineWidth: max(h * 0.008, 1))
                TapePack(radius: rLeft).position(left)
                TapePack(radius: rRight).position(right)
                // Lo que gira (lo único que se redibuja a 60 fps)
                ReelSpinners(motor: motor, left: left, right: right, rLeft: rLeft, rRight: rRight, hub: h * 0.078)
                // Etiqueta con la ventana recortada
                CassetteLabelShape(window: window, inset: CGRect(x: w * 0.05, y: h * 0.06, width: w * 0.90, height: h * 0.64))
                    .fill(Color(red: 0.96, green: 0.94, blue: 0.87), style: FillStyle(eoFill: true))
                VStack(spacing: h * 0.012) {
                    Rectangle().fill(stripe)
                    Rectangle().fill(stripe.opacity(0.55))
                }
                .frame(width: w * 0.90, height: h * 0.055)
                .position(x: w / 2, y: h * 0.635)
                HStack(spacing: w * 0.02) {
                    Text(side)
                        .font(.system(size: h * 0.10, weight: .black, design: .rounded))
                        .foregroundStyle(stripe)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title)
                            .font(.custom("Noteworthy-Bold", size: h * 0.085, relativeTo: .body))
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                        Text(artist)
                            .font(.custom("Noteworthy-Light", size: h * 0.06, relativeTo: .caption))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.45))
                    Spacer(minLength: 0)
                    Text("C-90")
                        .font(.system(size: h * 0.045, weight: .heavy))
                        .foregroundStyle(Color(white: 0.45))
                }
                .frame(width: w * 0.82, height: h * 0.2)
                .position(x: w / 2, y: h * 0.18)
                // Brillo del plástico de la ventana
                RoundedRectangle(cornerRadius: h * 0.03)
                    .fill(LinearGradient(colors: [.white.opacity(0.20), .clear, .white.opacity(0.06)], startPoint: .top, endPoint: .bottom))
                    .frame(width: window.width, height: window.height)
                    .position(x: window.midX, y: window.midY)
                    .allowsHitTesting(false)
                // Parte de abajo (cabezal) con sus agujeros
                Trapezoid()
                    .fill(LinearGradient(colors: [Color(white: 0.20), Color(white: 0.12)], startPoint: .top, endPoint: .bottom))
                    .frame(width: w * 0.66, height: h * 0.22)
                    .position(x: w / 2, y: h * 0.89)
                Rectangle().fill(Self.tape).frame(width: w * 0.56, height: max(h * 0.012, 1)).position(x: w / 2, y: h * 0.968)
                ForEach([0.36, 0.64], id: \.self) { x in
                    Circle().fill(Color.black).frame(width: h * 0.05, height: h * 0.05).position(x: w * x, y: h * 0.90)
                }
                ForEach([0.45, 0.55], id: \.self) { x in
                    RoundedRectangle(cornerRadius: 1).fill(Color.black).frame(width: h * 0.04, height: h * 0.05)
                        .position(x: w * x, y: h * 0.90)
                }
                ForEach(Array([CGPoint(x: 0.04, y: 0.06), CGPoint(x: 0.96, y: 0.06), CGPoint(x: 0.04, y: 0.94),
                               CGPoint(x: 0.96, y: 0.94), CGPoint(x: 0.5, y: 0.77)].enumerated()), id: \.offset) { _, p in
                    Screw().frame(width: h * 0.045, height: h * 0.045).position(x: w * p.x, y: h * p.y)
                }
            }
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.55), radius: 8, y: 4)
    }
}

/// Cinta enrollada en una bobina: marrón con anillos y el brillo fijo de la luz.
struct TapePack: View {
    let radius: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Color(red: 0.38, green: 0.24, blue: 0.15), CassetteTape.tape,
                                                  Color(red: 0.16, green: 0.09, blue: 0.06)],
                                         center: .center, startRadius: radius * 0.2, endRadius: radius))
            ForEach([0.55, 0.7, 0.85], id: \.self) { k in
                Circle().stroke(Color.white.opacity(0.04), lineWidth: 0.6)
                    .frame(width: radius * 2 * k, height: radius * 2 * k)
            }
            Circle().fill(AngularGradient(colors: [.clear, .white.opacity(0.10), .clear, .clear, .white.opacity(0.07), .clear, .clear],
                                          center: .center))
        }
        .frame(width: radius * 2, height: radius * 2)
    }
}

/// Ejes y marcas de la cinta que giran con el motor.
struct ReelSpinners: View {
    @ObservedObject var motor: ReelMotor
    let left: CGPoint
    let right: CGPoint
    let rLeft: CGFloat
    let rRight: CGFloat
    let hub: CGFloat

    var body: some View {
        ZStack {
            spinner(radius: rLeft, angle: motor.angles.left).position(left)
            spinner(radius: rRight, angle: motor.angles.right).position(right)
        }
    }

    private func spinner(radius: CGFloat, angle: Double) -> some View {
        let band = max(radius - hub, 1)
        return ZStack {
            // Irregularidades de la cinta: se ve que avanza
            Circle().trim(from: 0, to: 0.10)
                .stroke(Color.black.opacity(0.22), lineWidth: band * 0.7)
                .frame(width: radius + hub, height: radius + hub)
            Circle().trim(from: 0.48, to: 0.53)
                .stroke(Color.white.opacity(0.07), lineWidth: band * 0.6)
                .frame(width: radius + hub, height: radius + hub)
            ReelHub().frame(width: hub * 2, height: hub * 2)
        }
        .rotationEffect(.degrees(angle))
    }
}

/// Recorrido de la cinta desde cada bobina hasta los rodillos de abajo.
struct TapePath: Shape {
    let left: CGPoint
    let right: CGPoint
    let rLeft: CGFloat
    let rRight: CGFloat
    let size: CGSize

    func path(in rect: CGRect) -> Path {
        let w = size.width, h = size.height
        let rollerLeft = CGPoint(x: w * 0.17, y: h * 0.86)
        let rollerRight = CGPoint(x: w * 0.83, y: h * 0.86)
        var path = Path()
        path.move(to: CGPoint(x: left.x - rLeft * 0.92, y: left.y + rLeft * 0.38))
        path.addLine(to: rollerLeft)
        path.addLine(to: CGPoint(x: w * 0.22, y: h * 0.968))
        path.addLine(to: CGPoint(x: w * 0.78, y: h * 0.968))
        path.addLine(to: rollerRight)
        path.addLine(to: CGPoint(x: right.x + rRight * 0.92, y: right.y + rRight * 0.38))
        return path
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
                Circle().fill(LinearGradient(colors: [Color(white: 0.97), Color(white: 0.78)], startPoint: .top, endPoint: .bottom))
                Circle().fill(Color(white: 0.06)).frame(width: s * 0.62, height: s * 0.62)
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
            Circle().fill(LinearGradient(colors: [Color(white: 0.78), Color(white: 0.35)], startPoint: .top, endPoint: .bottom))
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
    var ink: Color = .white

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(String(format: "%03ld", max(value, 0)).enumerated()), id: \.offset) { _, digit in
                Text(String(digit))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(ink)
                    .frame(width: 12, height: 16)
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
                let alpha = 0.02 + 0.03 * abs(sin(Double(n) * 1.7))
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.6)), with: .color(.white.opacity(alpha)))
                y += 1.6
                n += 1
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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

// MARK: - Cambiar de vista

/// Cambiar entre la vista moderna y la de casete. Quien presenta el reproductor lo cierra y lo
/// vuelve a abrir con el aspecto nuevo (la de casete ocupa toda la pantalla).
struct PlayerStyleSwitcher {
    var run: (AppSettings.PlayerStyle) -> Void = { AppSettings.shared.playerStyle = $0 }
    func callAsFunction(_ style: AppSettings.PlayerStyle) { run(style) }
}

private struct PlayerStyleSwitcherKey: EnvironmentKey {
    static let defaultValue = PlayerStyleSwitcher()
}

extension EnvironmentValues {
    var switchPlayerStyle: PlayerStyleSwitcher {
        get { self[PlayerStyleSwitcherKey.self] }
        set { self[PlayerStyleSwitcherKey.self] = newValue }
    }
}

/// Presenta el reproductor: como hoja (moderno) o a pantalla completa (casete).
struct PlayerPresenter: ViewModifier {
    @Binding var isShown: Bool
    @ObservedObject private var settings = AppSettings.shared

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: shown(.modern)) {
                screen.presentationDragIndicator(.visible)
            }
            .fullScreenCover(isPresented: fullScreen) {
                screen
            }
    }

    private var screen: some View {
        PlayerScreen().environment(\.switchPlayerStyle, PlayerStyleSwitcher(run: switchTo))
    }

    private var fullScreen: Binding<Bool> {
        Binding(get: { isShown && settings.playerStyle.isFullScreen },
                set: { visible in if !visible && settings.playerStyle.isFullScreen { isShown = false } })
    }

    private func shown(_ style: AppSettings.PlayerStyle) -> Binding<Bool> {
        Binding(get: { isShown && settings.playerStyle == style },
                set: { visible in if !visible && settings.playerStyle == style { isShown = false } })
    }

    private func switchTo(_ style: AppSettings.PlayerStyle) {
        guard style != settings.playerStyle else { return }
        isShown = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            settings.playerStyle = style
            isShown = true
        }
    }
}

extension View {
    func playerPresenter(isShown: Binding<Bool>) -> some View {
        modifier(PlayerPresenter(isShown: isShown))
    }
}
