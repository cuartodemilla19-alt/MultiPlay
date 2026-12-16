import SwiftUI
import WebKit

struct YouTubeView: View {
    @EnvironmentObject private var yt: YouTubeController
    @State private var showFavorites = false

    var body: some View {
        NavigationStack {
            WebViewHost(webView: yt.webView)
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
                        Label(yt.blockerActive ? "Anuncios bloqueados" : "Bloqueador inactivo",
                              systemImage: yt.blockerActive ? "shield.lefthalf.filled" : "shield.slash")
                            .font(.caption.bold())
                            .foregroundStyle(yt.blockerActive ? .green : .orange)
                    }
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        Button { yt.addCurrentToFavorites() } label: { Image(systemName: "star") }
                        Button { showFavorites = true } label: { Image(systemName: "list.star") }
                        Button { yt.reload() } label: { Image(systemName: "arrow.clockwise") }
                    }
                }
                .sheet(isPresented: $showFavorites) { FavoritesSheet() }
        }
    }
}

struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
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
