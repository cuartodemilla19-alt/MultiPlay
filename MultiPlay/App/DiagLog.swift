import SwiftUI
import UIKit

/// Registro corto de lo que pasa con la pantalla bloqueada (órdenes, respuestas de la página…).
/// Solo vive en la memoria de este iPhone; el usuario puede copiarlo desde Ajustes.
final class DiagLog: ObservableObject {
    static let shared = DiagLog()
    @Published private(set) var lines: [String] = []
    private let maxLines = 250
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.S"
        return f
    }()

    private init() {}

    func add(_ text: String) {
        if Thread.isMainThread { append(text) } else { DispatchQueue.main.async { self.append(text) } }
    }

    private func append(_ text: String) {
        let state = UIApplication.shared.applicationState == .active ? "" : " ·bloq"
        lines.append("\(formatter.string(from: Date()))\(state)  \(text)")
        if lines.count > maxLines { lines.removeFirst(lines.count - maxLines) }
    }

    func clear() { lines = [] }

    var text: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return "Prisma \(version) · \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)\n" +
            lines.joined(separator: "\n")
    }
}

/// Ajustes → Registro de la pantalla bloqueada.
struct DiagLogView: View {
    @ObservedObject private var log = DiagLog.shared

    var body: some View {
        List {
            Section {
                Text("1. Pon una canción de YouTube y bloquea el iPhone.\n2. Prueba Siguiente, Anterior y la barra.\n3. Desbloquea, vuelve aquí y pulsa Copiar para enviarlo.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            Section {
                if log.lines.isEmpty {
                    Text("Aún no hay nada registrado.").foregroundStyle(Theme.secondaryText)
                }
                ForEach(Array(log.lines.enumerated().reversed()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .auroraBackground()
        .navigationTitle("Registro")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button("Borrar") { log.clear() }
                Button("Copiar") {
                    UIPasteboard.general.string = log.text
                    AppState.shared.toast("Registro copiado")
                }
            }
        }
    }
}
