import SwiftUI
import WebKit

/// Pestaña YouTube: la web completa con bloqueo de anuncios.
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
                    } else if yt.isLoading && yt.webView.url == nil {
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
                        let tint = yt.blockerActive ? Theme.accent : Color.orange
                        Label(shieldText, systemImage: yt.blockerActive ? "shield.lefthalf.filled" : "shield.slash")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(tint.opacity(0.12), in: Capsule())
                            .overlay(Capsule().strokeBorder(tint.opacity(0.6), lineWidth: 0.7))
                            .foregroundStyle(tint)
                    }
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        Menu {
                            if let item = yt.browserItem {
                                Section(item.title) {
                                    ItemMenuItems(item: item)
                                }
                            }
                            Button { yt.addCurrentToFavorites() } label: {
                                Label("Guardar página en favoritos", systemImage: "star")
                            }
                            Button { showFavorites = true } label: {
                                Label("Favoritos del navegador", systemImage: "list.star")
                            }
                            Button { yt.reload() } label: { Label("Recargar", systemImage: "arrow.clockwise") }
                            Toggle("Bloquear anuncios", isOn: Binding(get: { yt.blockerEnabled },
                                                                      set: { yt.setBlocker($0) }))
                            Toggle("Bloqueo fuerte", isOn: Binding(get: { yt.aggressiveMode },
                                                                   set: { yt.setAggressive($0) }))
                                .disabled(!yt.blockerEnabled)
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
                .sheet(isPresented: $showFavorites) { FavoritesSheet().appEnvironment() }
                .onAppear {
                    yt.releaseHoldForUser()
                    yt.loadHomeIfNeeded()
                }
        }
    }
}

struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    var interactive = true
    func makeUIView(context: Context) -> WebViewContainer { WebViewContainer(webView: webView, interactive: interactive) }
    func updateUIView(_ uiView: WebViewContainer, context: Context) {}
}

private struct FavoritesSheet: View {
    @EnvironmentObject private var yt: YouTubeController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if yt.favorites.isEmpty {
                    Text("Guarda un vídeo, canal o lista desde el menú ··· para volver a él. Los favoritos aparecen también en CarPlay.")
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
            .scrollContentBackground(.hidden)
            .auroraBackground()
            .navigationTitle("Favoritos")
            .toolbar { Button("Cerrar") { dismiss() } }
        }
        .preferredColorScheme(.dark)
    }
}
