import SwiftUI
import WebKit

/// Pestaña YouTube: la web completa con bloqueo de anuncios.
struct YouTubeView: View {
    @EnvironmentObject private var yt: YouTubeController
    @ObservedObject private var player = Player.shared
    @State private var showFavorites = false

    private var shieldText: String {
        guard yt.blockerActive else { return "Bloqueador inactivo" }
        return yt.adsBlocked > 0 ? "\(yt.adsBlocked) anuncios bloqueados" : "Bloqueador activo"
    }

    /// Música (reproductor: buscar y tocar) o Explorar (la web completa de YouTube).
    @AppStorage("youtubeTabExplore") private var explore = false
    @Namespace private var sectionNS

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                sectionPicker
                if explore {
                    webContent
                } else {
                    YouTubeMusicView()
                        .frame(maxWidth: 820)
                        .frame(maxWidth: .infinity)
                }
            }
            .auroraBackground()
            .withMiniPlayer()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .sheet(isPresented: $showFavorites) { FavoritesSheet().appEnvironment() }
            .onAppear { if explore { openWeb() } }
            .onChange(of: explore) { if $0 { openWeb() } }
        }
    }

    private func openWeb() {
        yt.releaseHoldForUser()
        yt.loadHomeIfNeeded()
    }

    private var sectionPicker: some View {
        HStack(spacing: 22) {
            sectionButton("Música", symbol: "music.note.list", selected: !explore) { explore = false }
            sectionButton("Explorar", symbol: "safari", selected: explore) { explore = true }
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: explore)
    }

    private func sectionButton(_ title: String, symbol: String, selected: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Label(title, systemImage: symbol)
                    .font(.system(size: 15, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.white : Theme.secondaryText)
                ZStack {
                    Capsule().fill(Color.clear).frame(height: 2.5)
                    if selected {
                        Capsule().fill(Theme.accentGradient).frame(height: 2.5)
                            .shadow(color: Theme.accent.opacity(0.6), radius: 4)
                            .matchedGeometryEffect(id: "section", in: sectionNS)
                    }
                }
            }
            .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(title == "Música" ? "youtubeSectionMusic" : "youtubeSectionExplore")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var webContent: some View {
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
                .background(Color.black)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
                    ToolbarItemGroup(placement: .navigationBarLeading) {
                        if explore {
                            Button { yt.goBack() } label: { Image(systemName: "chevron.backward") }
                                .disabled(!yt.canGoBack)
                            Menu {
                                ForEach(YouTubeController.Home.allCases) { home in
                                    Button(home.label) { yt.load(home) }
                                }
                            } label: { Image(systemName: "house") }
                        }
                    }
                    // Canción | Vídeo, como en YouTube Music (la misma opción que en el reproductor).
                    ToolbarItem(placement: .principal) {
                        ModeSwitch(video: $player.videoMode, compact: true)
                            .accessibilityIdentifier("youtubeModeSwitch")
                    }
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        let tint = yt.blockerActive ? Theme.accent : Color.orange
                        Image(systemName: yt.blockerActive ? "shield.lefthalf.filled" : "shield.slash")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(tint)
                            .accessibilityLabel(shieldText)
                        Menu {
                            Text(shieldText)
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
