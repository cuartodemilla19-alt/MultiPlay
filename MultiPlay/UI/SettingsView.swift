import SwiftUI

/// Pestaña Ajustes: sonido, YouTube, reproducción, conducción y temporizador.
struct SettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var sound = SoundSettings.shared
    @ObservedObject private var timer = SleepTimer.shared
    @ObservedObject private var driving = DrivingMode.shared
    @State private var showEQ = false
    @State private var showLog = false
    @State private var coverFlow: Album.Origin?

    var body: some View {
        NavigationStack {
            Form {
                soundSection
                youtubeSection
                playbackSection
                appearanceSection
                timerSection
                drivingSection
                infoSection
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Ajustes")
        }
        .sheet(isPresented: $showEQ) { EqualizerView(forYouTube: false) }
        .sheet(isPresented: $showLog) { LogView() }
        .fullScreenCover(item: $coverFlow) { CoverFlowView(origin: $0) }
    }

    // MARK: - Apariencia

    private var appearanceSection: some View {
        Section {
            Picker(selection: $settings.playerStyle) {
                ForEach(AppSettings.PlayerStyle.allCases) { Text($0.title).tag($0) }
            } label: {
                label("recordingtape", "Reproductor")
            }
            if settings.playerStyle == .cassette {
                Picker(selection: $settings.cassetteFinish) {
                    ForEach(AppSettings.CassetteFinish.allCases) { Text($0.title).tag($0) }
                } label: {
                    label("paintpalette", "Color del casete")
                }
            }
            if settings.playerStyle == .cd {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        label("opticaldisc", "Velocidad del disco")
                        Spacer()
                        Text(DiscSpeedPanel.describe(settings.discSpeed)).font(.footnote.monospacedDigit()).foregroundStyle(Theme.secondary)
                    }
                    Slider(value: $settings.discSpeed, in: AppSettings.discSpeedRange, step: 0.1)
                        .tint(Theme.violet)
                        .accessibilityLabel("Velocidad del disco")
                }
            }
            Button { coverFlow = .local } label: { label("square.stack.fill", "Álbumes de tu música").foregroundStyle(.white) }
            Button { coverFlow = .youtube } label: { label("square.stack", "Álbumes de Unlimited").foregroundStyle(.white) }
        } header: {
            Text("Apariencia")
        } footer: {
            Text("«Casete retro»: el reproductor ocupa toda la pantalla como un reproductor de casete portátil de los 80. La cinta gira y se enrolla mientras suena; mantén FF o REW para avanzar o rebobinar; con la música parada, EJECT abre la puerta para elegir otra canción. Todas las teclas vibran. Álbumes: Cover Flow, desliza las carátulas y toca la del centro para ver sus canciones.")
        }
    }

    // MARK: - Sonido

    private var soundSection: some View {
        Section {
            Button { showEQ = true } label: {
                row("slider.vertical.3", "Ecualizador", value: sound.enabled ? sound.presetName : "Apagado")
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    icon("waveform.path")
                    Text("Fundido entre canciones")
                    Spacer()
                    Text(settings.crossfade == 0 ? "No" : "\(Int(settings.crossfade)) s")
                        .foregroundStyle(Theme.secondary).monospacedDigit()
                }
                Slider(value: $settings.crossfade, in: 0...12, step: 1)
                    .accessibilityLabel("Fundido entre canciones")
                    .accessibilityValue(settings.crossfade == 0 ? "Sin fundido" : "\(Int(settings.crossfade)) segundos")
            }
            Toggle(isOn: $settings.smoothPause) { label("speaker.wave.1", "Pausa y play suaves") }
            Toggle(isOn: $sound.normalize) { label("dial.medium", "Volumen uniforme") }
            Toggle(isOn: $sound.mono) { label("circle.lefthalf.filled", "Sonido mono") }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    icon("arrow.left.and.right")
                    Text("Balance")
                    Spacer()
                    Text(balanceText).foregroundStyle(Theme.secondary)
                }
                Slider(value: $sound.balance, in: -1...1, step: 0.1)
                    .accessibilityLabel("Balance")
                    .accessibilityValue(balanceText)
            }
        } header: {
            Text("Sonido")
        } footer: {
            Text("El ecualizador, el fundido, el volumen uniforme, el mono y el balance se aplican a tu música. iOS no deja cambiar el sonido de las páginas web, así que en Unlimited no tienen efecto.")
        }
    }

    private var balanceText: String {
        let b = sound.balance
        if abs(b) < 0.05 { return "Centro" }
        return (b < 0 ? "Izq. " : "Der. ") + "\(Int(abs(b) * 100)) %"
    }

    // MARK: - YouTube

    private var youtubeSection: some View {
        Section {
            Picker(selection: $settings.youtubeQuality) {
                ForEach(AppSettings.YouTubeQuality.allCases) { Text($0.title).tag($0) }
            } label: {
                label("antenna.radiowaves.left.and.right", "Calidad")
            }
            Toggle(isOn: $settings.audioOnly) { label("music.note", "Solo audio") }
            Toggle(isOn: $settings.autoRadio) { label("dot.radiowaves.up.forward", "Seguir con canciones parecidas") }
        } header: {
            Text("Unlimited")
        } footer: {
            Text(settings.youtubeQuality.detail + " «Solo audio» evita que iOS trate la canción como un vídeo y la corte al bloquear el móvil. Unlimited reproduce la música con el reproductor oficial integrado de YouTube.")
        }
    }

    // MARK: - Reproducción

    private var playbackSection: some View {
        Section {
            Toggle(isOn: $settings.resumeOnLaunch) { label("clock.arrow.circlepath", "Seguir donde lo dejaste") }
            Toggle(isOn: $settings.pauseOnDisconnect) { label("headphones", "Pausar al desconectar") }
        } header: {
            Text("Reproducción")
        } footer: {
            Text("Al abrir la app vuelve la última canción, en pausa y en el mismo punto. «Pausar al desconectar»: al quitar los auriculares o salir del coche la música se para en vez de seguir por el altavoz.")
        }
    }

    // MARK: - Temporizador

    private var timerSection: some View {
        Section {
            if timer.isActive {
                HStack {
                    label("moon.fill", timer.summary)
                    Spacer()
                    Button("Cancelar", role: .destructive) { timer.cancel() }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SleepTimer.choices, id: \.self) { minutes in
                        chip("\(minutes) min", on: timer.mode == .minutes(minutes)) { timer.start(minutes: minutes) }
                    }
                    chip("Fin de la canción", on: timer.mode == .endOfSong) { timer.startEndOfSong() }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("Temporizador")
        } footer: {
            Text("Para la música pasado ese tiempo. Tu música baja el volumen poco a poco antes de parar.")
        }
    }

    // MARK: - Conducción

    private var drivingSection: some View {
        Section {
            Button { driving.isOn = true } label: {
                row("car.fill", "Abrir modo conducción", value: nil)
            }
            Toggle(isOn: $settings.drivingAutoOpen) { label("car.side", "Abrir al conectar al coche") }
            Toggle(isOn: $settings.drivingKeepAwake) { label("sun.max", "Pantalla siempre encendida") }
        } header: {
            Text("Conducción")
        } footer: {
            Text("Botones grandes y texto legible de un vistazo. Desliza a los lados para cambiar de canción. En CarPlay, Prisma aparece en «Ahora suena» y responde a los botones del volante.")
        }
    }

    // MARK: - Información

    private var infoSection: some View {
        Section {
            HStack {
                label("info.circle", "Versión")
                Spacer()
                Text(Bundle.main.version).foregroundStyle(Theme.secondary)
            }
            Button { showLog = true } label: { row("doc.text", "Registro", value: nil) }
        }
    }

    // MARK: - Piezas

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.cyan)
            .frame(width: 26)
    }

    private func label(_ systemImage: String, _ title: String) -> some View {
        HStack(spacing: 10) {
            icon(systemImage)
            Text(title)
        }
    }

    private func row(_ systemImage: String, _ title: String, value: String?) -> some View {
        HStack {
            label(systemImage, title).foregroundStyle(.white)
            Spacer()
            if let value { Text(value).foregroundStyle(Theme.secondary) }
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.tertiary)
        }
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Theme.tap(); action() } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(height: 36)
                .foregroundStyle(on ? Color.black : Color.white)
                .background {
                    if on { Capsule().fill(Theme.accent) } else { Capsule().fill(Theme.surfaceStrong) }
                }
        }
        .buttonStyle(.plain)
    }
}
