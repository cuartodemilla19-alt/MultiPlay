import SwiftUI
import WebKit

/// La pestaña YouTube: la web de YouTube con anuncios bloqueados y una barra mínima arriba.
struct YouTubeView: View {
    @ObservedObject private var youtube = YouTubeBrowser.shared
    @State private var query = ""
    @State private var showLog = false
    @State private var confirmReset = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { Theme.tap(); youtube.goBack() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 34, height: 38)
                }
                .disabled(!youtube.canGoBack)
                .opacity(youtube.canGoBack ? 1 : 0.3)
                .accessibilityLabel("Atrás")

                SearchField(placeholder: "Buscar en YouTube", text: $query) {
                    youtube.search(query)
                }

                Menu {
                    Button { youtube.goHome() } label: { Label("Inicio", systemImage: "house") }
                    Button { youtube.reload() } label: { Label("Recargar", systemImage: "arrow.clockwise") }
                    Section(youtube.blockerActive ? "Bloqueo de anuncios activo · \(youtube.adsSkipped) saltados"
                                                  : "Bloqueo de anuncios en la página") {
                        Button { showLog = true } label: { Label("Registro", systemImage: "doc.text") }
                        Button(role: .destructive) { confirmReset = true } label: {
                            Label("Restablecer YouTube", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 34, height: 38)
                }
                .accessibilityLabel("Más")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            ZStack(alignment: .top) {
                WebViewHost()
                if youtube.progress < 1 {
                    GeometryReader { geo in
                        Capsule().fill(Theme.accent)
                            .frame(width: geo.size.width * youtube.progress, height: 2)
                            .animation(.easeOut(duration: 0.2), value: youtube.progress)
                    }
                    .frame(height: 2)
                    .allowsHitTesting(false)
                }
            }
        }
        .background(Theme.background)
        .sheet(isPresented: $showLog) { LogView() }
        .confirmationDialog("¿Restablecer YouTube?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Borrar datos y recargar", role: .destructive) { youtube.resetData() }
        } message: {
            Text("Se borran las cookies y la caché de YouTube. Si habías iniciado sesión, tendrás que volver a hacerlo.")
        }
    }
}

/// Muestra el navegador de YouTube (siempre el mismo, para que no se corte lo que suena).
struct WebViewHost: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { YouTubeBrowser.shared.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// Registro para entender un fallo (se puede copiar y enviar).
struct LogView: View {
    @ObservedObject private var log = Log.shared
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(log.lines.isEmpty ? "Sin entradas todavía." : log.text)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding()
            }
            .background(Theme.background)
            .navigationTitle("Registro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(copied ? "Copiado" : "Copiar") {
                        UIPasteboard.general.string = "Prisma \(Bundle.main.version)\n" + log.text
                        copied = true
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

extension Bundle {
    var version: String {
        let short = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}
