import SwiftUI

struct SpotifyView: View {
    @EnvironmentObject private var spotify: SpotifyController

    var body: some View {
        List {
                if !SpotifyController.isSDKAvailable {
                    Section("Configuración pendiente") {
                        Text("Añade el Spotify iOS SDK (SpotifyiOS) al proyecto y escribe tu Client ID en SpotifyController.swift. Consulta el README.")
                            .foregroundStyle(.secondary)
                    }
                } else if !spotify.isConnected {
                    Section {
                        Button {
                            spotify.connect()
                        } label: {
                            Label("Conectar con Spotify", systemImage: "link")
                        }
                        Text("Necesitas la app de Spotify instalada y con sesión iniciada. El audio se reproduce en Spotify y MultiPlay lo controla.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let err = spotify.lastError {
                            Text(err).font(.footnote).foregroundStyle(.red)
                        }
                    }
                } else {
                    Section("Ahora suena") {
                        HStack(spacing: 14) {
                            ArtworkView(image: spotify.artwork, placeholder: "music.note", cornerRadius: 12)
                                .frame(width: 84, height: 84)
                            VStack(alignment: .leading) {
                                Text(spotify.trackName.isEmpty ? "—" : spotify.trackName).font(.headline).lineLimit(2)
                                Text(spotify.artistName).foregroundStyle(.secondary)
                            }
                        }
                        HStack {
                            Spacer()
                            Button { spotify.previous() } label: { Image(systemName: "backward.fill") }
                            Spacer()
                            Button { spotify.isPaused ? spotify.resume() : spotify.pause() } label: {
                                Image(systemName: spotify.isPaused ? "play.circle.fill" : "pause.circle.fill").font(.system(size: 44))
                            }
                            Spacer()
                            Button { spotify.next() } label: { Image(systemName: "forward.fill") }
                            Spacer()
                        }
                        .buttonStyle(.plain)
                        .font(.title2)
                    }
                    Section("Para ti") {
                        ForEach(spotify.recommended) { item in
                            Button {
                                spotify.play(item)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(item.title)
                                    if !item.subtitle.isEmpty {
                                        Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .refreshable { spotify.refreshRecommended() }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .tint(Theme.color(for: .spotify))
            .navigationTitle("Spotify")
            .navigationBarTitleDisplayMode(.inline)
            .withMiniPlayer()
    }
}
