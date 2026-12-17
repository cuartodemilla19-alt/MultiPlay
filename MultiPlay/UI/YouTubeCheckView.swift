import SwiftUI
import WebKit

/// Ajustes → Probar YouTube: pone una canción de prueba y dice, en claro, si suena, por qué camino
/// y cuánto tarda. Si no suena, muestra lo que dijo YouTube. También limpia la caché de YouTube.
struct YouTubeCheckView: View {
    @EnvironmentObject private var player: Player
    @ObservedObject private var log = DiagLog.shared
    @ObservedObject private var yt = YouTubeController.shared

    @State private var running = false
    @State private var verdict: (ok: Bool, text: String)?
    @State private var firstLine = 0
    @State private var askClear = false
    @State private var clearing = false

    static let testItem = MediaItem(kind: .youtube, ref: "kJQP7kiw5Fk", title: "Despacito (prueba)",
                                    artist: "Luis Fonsi", duration: 282)

    var body: some View {
        List {
            Section {
                Button {
                    runTest()
                } label: {
                    Label(running ? "Probando…" : "Probar ahora", systemImage: "waveform.badge.magnifyingglass")
                }
                .disabled(running)
                .accessibilityIdentifier("youtubeCheckRun")
                if let verdict {
                    Label(verdict.text, systemImage: verdict.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(verdict.ok ? .green : .red)
                        .accessibilityIdentifier("youtubeCheckVerdict")
                }
            } footer: {
                Text("Pone una canción de prueba de YouTube y mide cuánto tarda en sonar.")
            }

            if !testLines.isEmpty {
                Section("Qué pasó") {
                    ForEach(Array(testLines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.footnote.monospaced())
                    }
                    Button("Copiar informe") { UIPasteboard.general.string = testLines.joined(separator: "\n") }
                }
            }

            Section {
                Button(role: .destructive) {
                    askClear = true
                } label: {
                    Label(clearing ? "Limpiando…" : "Limpiar caché de YouTube", systemImage: "trash")
                }
                .disabled(clearing)
                .accessibilityIdentifier("youtubeClearCache")
            } footer: {
                Text("Borra lo que YouTube guardó en la app (incluida la sesión iniciada) y vuelve a preparar el reproductor. Úsalo si YouTube deja de sonar.")
            }
        }
        .navigationTitle("Probar YouTube")
        .confirmationDialog("¿Limpiar la caché de YouTube?", isPresented: $askClear, titleVisibility: .visible) {
            Button("Limpiar", role: .destructive) { clear() }
        } message: {
            Text("Si tenías la sesión de YouTube iniciada en la app, tendrás que volver a entrar.")
        }
    }

    private var testLines: [String] {
        guard running || verdict != nil, firstLine <= log.lines.count else { return [] }
        return Array(log.lines[firstLine...])
    }

    private func runTest() {
        verdict = nil
        firstLine = log.lines.count
        running = true
        let item = Self.testItem
        let t0 = Date()
        DiagLog.shared.add("— Prueba de YouTube —")
        player.play([item], from: "Prueba de YouTube")
        func check(_ n: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let dt = Date().timeIntervalSince(t0)
                if player.current?.id == item.id, player.isPlaying, player.elapsed > 0.3 {
                    let path = YouTubeBackend.engineActive
                        ? "motor rápido (\(YouTubeEngine.shared.variant.label))" : "web de YouTube"
                    finish(true, String(format: "Suena en %.1f s por %@", dt, path))
                } else if player.current?.id != item.id {
                    finish(false, "La prueba se interrumpió (cambió la canción)")
                } else if n >= 60 {
                    var why = player.notice ?? ""
                    if yt.needsSignIn { why = "YouTube pide iniciar sesión (botón «Iniciar sesión» en la pestaña YouTube)" }
                    if why.isEmpty { why = YouTubeEngine.shared.lastPlayerMessage }
                    if why.isEmpty { why = "no empezó en 30 s" }
                    finish(false, "No suena: " + why)
                } else {
                    check(n + 1)
                }
            }
        }
        check(0)
    }

    private func finish(_ ok: Bool, _ text: String) {
        DiagLog.shared.add("Resultado de la prueba: " + text)
        verdict = (ok, text)
        running = false
        if ok { player.pause() }
    }

    private func clear() {
        clearing = true
        YouTubeBackend.clearCache {
            clearing = false
            verdict = nil
            AppState.shared.toast("Caché de YouTube limpia")
        }
    }
}
