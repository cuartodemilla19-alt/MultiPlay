import SwiftUI

/// Tarjeta del DJ en Unlimited: encenderlo con un toque, elegir el rumbo y ver por qué suena lo que suena.
struct DJCard: View {
    @ObservedObject var dj: DJ
    @ObservedObject var status: PlayingStatus
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                DJBadge(active: dj.isOn && status.isPlaying)
                VStack(alignment: .leading, spacing: 3) {
                    Text("DJ").font(.caption2.weight(.heavy)).tracking(1.4).foregroundStyle(Theme.cyan)
                    Text(dj.isOn ? "Tu DJ está pinchando" : "Tu DJ personal").font(.title3.weight(.bold))
                    Text(subtitle).font(.caption).foregroundStyle(Theme.secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                if dj.isLoading {
                    ProgressView().tint(.white).frame(width: 52, height: 52)
                } else {
                    Button {
                        Theme.tap()
                        if dj.isOn { onOpen() } else { Task { await dj.start() } }
                    } label: {
                        Image(systemName: dj.isOn ? "list.bullet" : "play.fill")
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 52, height: 52)
                            .background(Circle().fill(Theme.accent))
                    }
                    .buttonStyle(Pressable())
                    .accessibilityLabel(dj.isOn ? "Ver lo que pone el DJ" : "Poner el DJ")
                }
            }
            MoodPicker(dj: dj)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 1.0, green: 0.30, blue: 0.55).opacity(0.30), Theme.violet.opacity(0.30)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .contentShape(Rectangle())
        .onTapGesture { if dj.isOn { Theme.tap(); onOpen() } }
    }

    private var subtitle: String {
        if let message = dj.message { return message }
        if dj.isOn, let reason = dj.reason(for: status.currentID) { return reason }
        if dj.isOn { return dj.mood.title }
        return "Elige canciones según lo que te gusta y lo que escuchaste hace poco, sin parar"
    }
}

/// Lo que busca el DJ: lo de siempre, equilibrado o descubrir. Encendido, cambia lo que viene después.
struct MoodPicker: View {
    @ObservedObject var dj: DJ

    var body: some View {
        HStack(spacing: 8) {
            ForEach(DJ.Mood.allCases) { mood in
                Button {
                    Theme.tap()
                    if dj.isOn { Task { await dj.retune(mood) } } else { dj.mood = mood }
                } label: {
                    Label(mood.title, systemImage: mood.icon)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .foregroundStyle(dj.mood == mood ? Color.black : Color.white)
                        .background(Capsule().fill(dj.mood == mood ? AnyShapeStyle(Color.white) : AnyShapeStyle(Theme.surfaceStrong)))
                }
                .buttonStyle(Pressable())
                .accessibilityAddTraits(dj.mood == mood ? .isSelected : [])
            }
        }
    }
}

/// Plato de DJ que gira mientras suena.
struct DJBadge: View {
    let active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { context in
            let angle = active ? context.date.timeIntervalSinceReferenceDate * 120 : 0
            ZStack {
                Circle().fill(Color(white: 0.08))
                ForEach(0..<4, id: \.self) { ring in
                    Circle().stroke(Color.white.opacity(0.08), lineWidth: 1)
                        .padding(CGFloat(5 + ring * 5))
                }
                Circle().fill(Theme.accent).frame(width: 16, height: 16)
                Circle().fill(Color.black).frame(width: 4, height: 4)
                Capsule().fill(Color.white.opacity(0.35)).frame(width: 2, height: 8).offset(y: -18)
            }
            .rotationEffect(.degrees(angle.truncatingRemainder(dividingBy: 360)))
        }
        .frame(width: 52, height: 52)
        .accessibilityHidden(true)
    }
}

/// La cabina del DJ: lo que suena y por qué, lo que viene, el rumbo y la voz.
struct DJView: View {
    @ObservedObject private var dj = DJ.shared
    @ObservedObject private var status = PlayingStatus.youtube
    private let player = YouTubePlayer.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        DJBadge(active: dj.isOn && status.isPlaying)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(dj.isOn ? "Pinchando: \(dj.mood.title)" : "El DJ está apagado").font(.headline)
                            if let reason = dj.reason(for: status.currentID) {
                                Text(reason).font(.subheadline).foregroundStyle(Theme.cyan)
                            } else if let message = dj.message {
                                Text(message).font(.subheadline).foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    MoodPicker(dj: dj)
                        .listRowBackground(Color.clear)
                    Toggle(isOn: $dj.voice) {
                        Label("Voz del DJ", systemImage: "waveform.and.mic")
                    }
                    .tint(Theme.violet)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Con la voz, el DJ presenta algunas canciones y baja la música un momento mientras habla.")
                        if dj.voice {
                            let chosen = DJVoice.chosen
                            Text("Voz: \(DJVoice.describe(chosen))")
                            if DJVoice.canImprove(chosen) {
                                Text("Para que suene más natural, descarga una voz de mujer «Mejorada» o «Premium» de Español (Colombia) en Ajustes › Accesibilidad › Contenido leído › Voces › Español. El DJ la usará sola.")
                            }
                        }
                    }
                }

                if dj.isOn {
                    let upcoming = upcomingPicks
                    if !upcoming.isEmpty {
                        Section("A continuación") {
                            ForEach(Array(upcoming.prefix(20).enumerated()), id: \.element.id) { offset, pick in
                                row(pick, position: player.index + 1 + offset)
                            }
                        }
                    }
                    Section {
                        Button(role: .destructive) {
                            Theme.tap()
                            dj.stop()
                        } label: {
                            Label("Apagar el DJ", systemImage: "stop.circle")
                        }
                    } footer: {
                        Text("Lo que suena sigue sonando; después vuelve la radio normal.")
                    }
                } else {
                    Section {
                        Button {
                            Theme.tap()
                            Task { await dj.start() }
                        } label: {
                            Label(dj.isLoading ? "Preparando…" : "Poner el DJ", systemImage: "play.fill")
                                .font(.headline)
                        }
                        .disabled(dj.isLoading)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("DJ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    /// Lo que viene en la cola, con el motivo del DJ.
    private var upcomingPicks: [DJ.Pick] {
        let queue = player.queue
        guard player.index + 1 < queue.count else { return [] }
        return queue[(player.index + 1)...].map { song in
            DJ.Pick(song: song, reason: dj.reason(for: song.id) ?? "Te puede gustar", kind: .discovery)
        }
    }

    private func row(_ pick: DJ.Pick, position: Int) -> some View {
        Button {
            Theme.tap()
            player.jump(to: position)
        } label: {
            HStack(spacing: 12) {
                RemoteArtwork(url: pick.song.thumbnailURL, size: 46, radius: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pick.song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(pick.song.artist).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                    Text(pick.reason).font(.caption2).foregroundStyle(Theme.cyan.opacity(0.9)).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
    }
}
