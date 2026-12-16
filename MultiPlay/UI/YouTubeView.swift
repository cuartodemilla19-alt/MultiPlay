import SwiftUI
import WebKit

struct YouTubeView: View {
    @EnvironmentObject private var yt: YouTubeController
    @State private var showFavorites = false

    private var shieldText: String {
        guard yt.blockerActive else { return "Bloqueador inactivo" }
        return yt.adsBlocked > 0 ? "\(yt.adsBlocked) anuncios bloqueados" : "Bloqueador activo"
    }

    var body: some View {
        NavigationStack {
            WebViewHost(webView: yt.webView)
                .overlay {
                    if let error = yt.loadError {
                        VStack(spacing: 12) {
                            Image(systemName: "wifi.exclamationmark").font(.largeTitle)
                            Text("No se pudo cargar YouTube").font(.headline)
                            Text(error).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button("Reintentar") { yt.reload() }.buttonStyle(.borderedProminent)
                        }
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .padding()
                    } else if yt.isLoading && yt.title.isEmpty {
                        ProgressView().tint(.white)
                    }
                }
                .background(Color.black.ignoresSafeArea())
                .withMiniPlayer()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .navigationBarLeading) {
                        Button { yt.goBack() } label: { Image(systemName: "chevron.backward") }
                            .disabled(!yt.canGoBack)
                        Menu {
                            ForEach(YouTubeController.Home.allCases) { home in
                                Button(home.label) { yt.load(home) }
                            }
                        } label: { Image(systemName: "house") }
                    }
                    ToolbarItem(placement: .principal) {
                        Label(shieldText, systemImage: yt.blockerActive ? "shield.lefthalf.filled" : "shield.slash")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background((yt.blockerActive ? Color.green : Color.orange).opacity(0.18), in: Capsule())
                            .foregroundStyle(yt.blockerActive ? .green : .orange)
                    }
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        Button { yt.addCurrentToFavorites() } label: { Image(systemName: "star") }
                        Button { showFavorites = true } label: { Image(systemName: "list.star") }
                        Menu {
                            Button { yt.reload() } label: { Label("Recargar", systemImage: "arrow.clockwise") }
                            Toggle("Bloquear anuncios", isOn: Binding(get: { yt.blockerEnabled },
                                                                      set: { yt.setBlocker($0) }))
                            Toggle("Bloqueo fuerte", isOn: Binding(get: { yt.aggressiveMode },
                                                                   set: { yt.setAggressive($0) }))
                                .disabled(!yt.blockerEnabled)
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
                .sheet(isPresented: $showFavorites) { FavoritesSheet() }
        }
    }
}

struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WebViewContainer { WebViewContainer(webView: webView) }
    func updateUIView(_ uiView: WebViewContainer, context: Context) {}
}

private struct FavoritesSheet: View {
    @EnvironmentObject private var yt: YouTubeController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if yt.favorites.isEmpty {
                    Text("Pulsa ★ en un vídeo o lista para guardarlo. Los favoritos aparecen también en CarPlay.")
                        .foregroundStyle(.secondary)
                }
                ForEach(yt.favorites) { fav in
                    Button(fav.title) {
                        yt.load(urlString: fav.url, autoplay: true)
                        dismiss()
                    }
                }
                .onDelete { yt.removeFavorites(at: $0) }
            }
            .navigationTitle("Favoritos")
            .toolbar { Button("Cerrar") { dismiss() } }
        }
    }
}
