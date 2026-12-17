import SwiftUI

// MARK: - Ecualizador

/// Ecualizador de 10 bandas con presets, preamplificador, balance, mono, limitador y velocidad.
struct EqualizerView: View {
    @EnvironmentObject private var effects: AudioEffects
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    powerCard
                    presets
                    bands
                    actions
                    soundSection
                    youtubeSection
                    Text("El ecualizador se aplica a la música importada, la del iPhone sin protección, las radios y los enlaces de audio. Las canciones de Apple Music con protección se reproducen con el reproductor del sistema y no se pueden ecualizar.")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(16)
                .padding(.bottom, 20)
            }
            .auroraBackground()
            .navigationTitle("Ecualizador")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var powerCard: some View {
        Toggle(isOn: $effects.enabled) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Ecualizador").font(.headline)
                Text(effects.enabled ? "Preset: \(effects.presetName)" : "Desactivado")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .tint(Theme.accent)
        .padding(14)
        .panel(cornerRadius: 16)
    }

    private var presets: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(effects.allPresets) { preset in
                    let custom = effects.customPresets.contains(preset)
                    Chip(title: preset.name, selected: effects.enabled && effects.presetName == preset.name) {
                        withAnimation(.easeOut(duration: 0.2)) { effects.apply(preset) }
                    }
                    .contextMenu {
                        if custom {
                            Button(role: .destructive) { effects.deletePreset(preset) } label: {
                                Label("Borrar preset", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    private var bands: some View {
        VStack(spacing: 10) {
            ZStack {
                EQCurve(gains: effects.gains)
                    .stroke(Theme.accent.opacity(effects.enabled ? 0.55 : 0.2),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .padding(.horizontal, 14)
                    .allowsHitTesting(false)
                HStack(spacing: 0) {
                    ForEach(0..<10, id: \.self) { band in
                        VStack(spacing: 6) {
                            Text(gainText(effects.gains[band]))
                                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Theme.secondaryText)
                            VerticalGainSlider(value: Binding(get: { effects.gains[band] },
                                                              set: { effects.setGain($0, band: band) }),
                                               range: AudioEffects.maxGain)
                            Text(AudioEffects.bandLabels[band])
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 220)
            .opacity(effects.enabled ? 1 : 0.45)

            HStack(spacing: 12) {
                Text("Preamp").font(.subheadline.weight(.semibold))
                Slider(value: Binding(get: { effects.preamp },
                                      set: { effects.preamp = $0; effects.presetName = "Personalizado" }),
                       in: -12...12, step: 0.5)
                    .tint(Theme.accent)
                Text(gainText(effects.preamp))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 48, alignment: .trailing)
            }
            .opacity(effects.enabled ? 1 : 0.45)
        }
        .padding(14)
        .panel(cornerRadius: 16)
        .disabled(!effects.enabled)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                Prompt.text(title: "Guardar preset", message: "Guarda los ajustes actuales con un nombre.",
                            placeholder: "Nombre", action: "Guardar") { name in
                    effects.saveCurrent(as: name)
                    AppState.shared.toast("Preset guardado")
                }
            } label: {
                Label("Guardar preset", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            Button { withAnimation { effects.reset() } } label: {
                Label("Restablecer", systemImage: "arrow.counterclockwise")
                    .frame(maxWidth: .infinity)
            }
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.bordered)
        .tint(.white)
    }

    private var soundSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sonido").font(.headline)
            VStack(spacing: 6) {
                HStack {
                    Text("Balance").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(balanceText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                }
                HStack(spacing: 10) {
                    Text("I").font(.caption.weight(.bold))
                    Slider(value: $effects.balance, in: -1...1, step: 0.05).tint(Theme.accent)
                    Text("D").font(.caption.weight(.bold))
                }
            }
            Toggle(isOn: $effects.mono) {
                setting("Audio mono", "Une los dos canales: útil con un solo auricular.")
            }
            Toggle(isOn: $effects.limiter) {
                setting("Evitar distorsión", "Limita los picos cuando subes mucho las bandas.")
            }
            VStack(alignment: .leading, spacing: 8) {
                setting("Velocidad de reproducción", "Cambia la velocidad sin cambiar el tono de la voz.")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(AudioEffects.speeds, id: \.self) { s in
                            Chip(title: SpeedMenu.label(s), selected: effects.speed == s) { effects.speed = s }
                        }
                    }
                }
            }
        }
        .tint(Theme.accent)
        .padding(14)
        .panel(cornerRadius: 16)
    }

    private var youtubeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $effects.webEQ) {
                setting("Ecualizar también YouTube (experimental)",
                        "Procesa el audio dentro del reproductor de YouTube. Si un vídeo se queda sin sonido, se desactiva solo. Puede no funcionar con la pantalla bloqueada.")
            }
            .tint(Theme.accent)
        }
        .padding(14)
        .panel(cornerRadius: 16)
    }

    private func setting(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(detail).font(.caption).foregroundStyle(Theme.secondaryText)
        }
    }

    private var balanceText: String {
        let b = effects.balance
        if abs(b) < 0.01 { return "Centro" }
        return b < 0 ? "Izq. \(Int(-b * 100)) %" : "Der. \(Int(b * 100)) %"
    }

    private func gainText(_ g: Float) -> String {
        let v = (g * 10).rounded() / 10
        if abs(v) < 0.05 { return "0 dB" }
        return (v > 0 ? "+" : "") + String(format: "%g", v) + " dB"
    }
}

/// Deslizador vertical de una banda (doble toque = 0 dB).
struct VerticalGainSlider: View {
    @Binding var value: Float
    let range: Float

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let fraction = CGFloat((value + range) / (2 * range))
            let y = h * (1 - fraction)
            ZStack(alignment: .top) {
                Capsule().fill(Color.white.opacity(0.14)).frame(width: 4)
                Rectangle().fill(Color.white.opacity(0.3)).frame(width: 12, height: 1).offset(y: h / 2)
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 4, height: abs(y - h / 2))
                    .offset(y: min(y, h / 2))
                Circle()
                    .fill(Color.white)
                    .frame(width: 18, height: 18)
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                    .offset(y: y - 9)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { g in
                    let f = 1 - min(max(g.location.y / max(h, 1), 0), 1)
                    let raw = Float(f) * 2 * range - range
                    value = (raw * 2).rounded() / 2
                }
            )
            .onTapGesture(count: 2) { value = 0 }
        }
    }
}

/// Curva aproximada de la ecualización (decorativa).
struct EQCurve: Shape {
    let gains: [Float]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard gains.count > 1 else { return path }
        let top: CGFloat = 20, bottom: CGFloat = 22
        let usable = rect.height - top - bottom
        let points = gains.enumerated().map { i, g -> CGPoint in
            let x = rect.minX + rect.width * (CGFloat(i) + 0.5) / CGFloat(gains.count)
            let f = CGFloat((g + AudioEffects.maxGain) / (2 * AudioEffects.maxGain))
            return CGPoint(x: x, y: top + usable * (1 - f))
        }
        path.move(to: points[0])
        for i in 1..<points.count {
            let p0 = points[i - 1], p1 = points[i]
            let mid = CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2)
            path.addQuadCurve(to: mid, control: p0)
            if i == points.count - 1 { path.addQuadCurve(to: p1, control: mid) }
        }
        return path
    }
}

// MARK: - Estadísticas

/// Lo que más escuchas, cuando quieras (no solo una vez al año).
struct StatsView: View {
    @EnvironmentObject private var library: UserLibrary
    @EnvironmentObject private var player: Player

    var body: some View {
        let top = Array(library.topItems.prefix(10))
        let artists = Array(library.topArtists.prefix(8))
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 12) {
                    statTile("Esta semana", Theme.duration(library.seconds(lastDays: 7)))
                    statTile("Este mes", Theme.duration(library.seconds(lastDays: 30)))
                    statTile("Total", Theme.duration(library.stats.totalSeconds))
                }
                dailyChart

                if !artists.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Tus artistas más escuchados").font(.title3.bold())
                        let maxSeconds = artists.first?.seconds ?? 1
                        ForEach(Array(artists.enumerated()), id: \.offset) { i, artist in
                            Button { AppState.shared.search(artist.name) } label: {
                                HStack(spacing: 12) {
                                    Text("\(i + 1)")
                                        .font(.headline.monospacedDigit())
                                        .foregroundStyle(Theme.secondaryText)
                                        .frame(width: 22)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(artist.name).font(.body.weight(.semibold)).foregroundStyle(.white)
                                        GeometryReader { geo in
                                            Capsule()
                                                .fill(Theme.statsGradient)
                                                .frame(width: max(6, geo.size.width * artist.seconds / max(maxSeconds, 1)))
                                        }
                                        .frame(height: 6)
                                    }
                                    Text(Theme.duration(artist.seconds))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(Theme.secondaryText)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !top.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Tus canciones más escuchadas").font(.title3.bold())
                            Spacer()
                            Button {
                                player.play(top.map { $0.item }, from: "Tus más escuchadas")
                            } label: {
                                Image(systemName: "play.circle.fill").font(.title).foregroundStyle(Theme.accent)
                            }
                        }
                        ForEach(Array(top.enumerated()), id: \.offset) { i, entry in
                            HStack(spacing: 8) {
                                Text("\(i + 1)")
                                    .font(.headline.monospacedDigit())
                                    .foregroundStyle(Theme.secondaryText)
                                    .frame(width: 22)
                                ItemRow(item: entry.item) {
                                    player.play(top.map { $0.item }, startAt: i, from: "Tus más escuchadas")
                                }
                                Text("\(entry.plays)×")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                    }
                }

                if top.isEmpty && artists.isEmpty {
                    Text("Escucha música un rato y aquí verás tus canciones, artistas y minutos de escucha.")
                        .foregroundStyle(Theme.secondaryText)
                }

                Button(role: .destructive) {
                    Prompt.confirm(title: "¿Borrar estadísticas?",
                                   message: "Se borrarán los minutos y las reproducciones contadas.",
                                   action: "Borrar") { library.clearStats() }
                } label: {
                    Label("Borrar estadísticas", systemImage: "trash").font(.subheadline)
                }
                .padding(.top, 8)
            }
            .foregroundStyle(.white)
            .padding(16)
            .padding(.bottom, 24)
        }
        .auroraBackground()
        .navigationTitle("Tus estadísticas")
        .navigationBarTitleDisplayMode(.inline)
        .withMiniPlayer()
        .onAppear { library.saveStatsIfNeeded() }
    }

    private func statTile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.85))
            Text(value).font(.headline.weight(.heavy)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.statsGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// Minutos escuchados en los últimos 14 días.
    private var dailyChart: some View {
        let days: [(label: String, seconds: Double)] = (0..<14).reversed().map { back in
            let date = Calendar.current.date(byAdding: .day, value: -back, to: Date()) ?? Date()
            let key = UserLibrary.dayKey(date)
            let label = back == 0 ? "Hoy" : String(Calendar.current.component(.day, from: date))
            return (label, library.stats.daySeconds[key] ?? 0)
        }
        let maxValue = max(days.map { $0.seconds }.max() ?? 0, 60)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Últimos 14 días").font(.title3.bold())
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(day.seconds > 0 ? Theme.accent : Color.white.opacity(0.1))
                            .frame(height: max(4, 110 * day.seconds / maxValue))
                        Text(day.label)
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 130, alignment: .bottom)
        }
        .padding(14)
        .panel(cornerRadius: 16)
    }
}

// MARK: - Ajustes

struct SettingsView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: UserLibrary
    @EnvironmentObject private var youtube: YouTubeController
    @EnvironmentObject private var effects: AudioEffects
    @Environment(\.dismiss) private var dismiss
    @AppStorage("recentSearches") private var recentSearchesRaw = ""
    @State private var showEQ = false
    @AppStorage(NowPlayingAnchor.defaultsKey) private var lockScreenAnchor = false
    @AppStorage(YouTubeEngine.defaultsKey) private var fastEngine = true

    var body: some View {
        NavigationStack {
            Form {
                Section("Reproducción") {
                    Toggle("Reproducción automática al acabar la cola", isOn: $player.autoRadio)
                    Toggle("YouTube en modo vídeo", isOn: $player.videoMode)
                    Button { showEQ = true } label: {
                        HStack {
                            Text("Ecualizador y sonido").foregroundStyle(.white)
                            Spacer()
                            Text(effects.enabled ? effects.presetName : "Desactivado")
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
                Section {
                    Toggle("Controles completos con YouTube", isOn: $lockScreenAnchor)
                        .onChange(of: lockScreenAnchor) { _ in NowPlayingAnchor.shared.refresh() }
                    NavigationLink {
                        DiagLogView()
                    } label: {
                        Label("Registro de diagnóstico", systemImage: "list.bullet.rectangle")
                    }
                } header: {
                    Text("Pantalla bloqueada")
                } footer: {
                    Text("Con canciones de YouTube, iOS puede mostrar solo reproducir y pausa. Si no ves Siguiente, Anterior o la barra para avanzar, activa esta opción: la app mantiene un sonido silencioso para quedarse con los controles.")
                }
                Section {
                    Toggle("Motor rápido", isOn: $fastEngine)
                        .onChange(of: fastEngine) { on in if on { YouTubeEngine.shared.start() } }
                    NavigationLink {
                        YouTubeCheckView()
                    } label: {
                        Label("Probar YouTube y limpiar caché", systemImage: "stethoscope")
                    }
                    .accessibilityIdentifier("youtubeCheckLink")
                } header: {
                    Text("Reproducción de YouTube")
                } footer: {
                    Text("Las canciones suenan con un reproductor ligero que está siempre listo: empiezan mucho antes. Si un vídeo no lo admite, se usa la web de YouTube automáticamente. Apágalo solo si notas algún problema.")
                }
                Section("YouTube") {
                    Toggle("Bloquear anuncios", isOn: Binding(get: { youtube.blockerEnabled },
                                                              set: { youtube.setBlocker($0) }))
                    Toggle("Bloqueo fuerte", isOn: Binding(get: { youtube.aggressiveMode },
                                                           set: { youtube.setAggressive($0) }))
                        .disabled(!youtube.blockerEnabled)
                }
                Section {
                    NavigationLink {
                        ItemCollectionView(title: "Canciones ocultas",
                                           items: library.hidden,
                                           gradient: Theme.hiddenGradient,
                                           symbol: "eye.slash.fill",
                                           emptyText: "Oculta canciones desde su menú ··· para que no suenen en listas, aleatorio ni radio.")
                    } label: {
                        HStack {
                            Text("Canciones ocultas")
                            Spacer()
                            Text("\(library.hidden.count)").foregroundStyle(Theme.secondaryText)
                        }
                    }
                    Button("Borrar historial de escucha", role: .destructive) {
                        Prompt.confirm(title: "¿Borrar el historial?", message: "Se vaciará «Escuchado recientemente».",
                                       action: "Borrar") { library.clearRecent() }
                    }
                    Button("Borrar búsquedas recientes", role: .destructive) {
                        recentSearchesRaw = ""
                        AppState.shared.toast("Búsquedas borradas")
                    }
                    Button("Borrar estadísticas", role: .destructive) {
                        Prompt.confirm(title: "¿Borrar estadísticas?", message: nil, action: "Borrar") {
                            library.clearStats()
                        }
                    }
                } header: {
                    Text("Privacidad")
                } footer: {
                    Text("Todo se guarda solo en este iPhone. Prisma no tiene cuentas ni envía tu historial a ningún servidor.")
                }
                Section("Acerca de") {
                    HStack {
                        Text("Versión")
                        Spacer()
                        VersionBadge()
                    }
                    Text("Letras: LRCLIB · Radios: radio-browser.info · Música: tu iPhone, YouTube y SoundCloud.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .tint(Theme.accent)
            .scrollContentBackground(.hidden)
            .auroraBackground()
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
            .sheet(isPresented: $showEQ) { EqualizerView().appEnvironment() }
        }
        .preferredColorScheme(.dark)
    }
}
