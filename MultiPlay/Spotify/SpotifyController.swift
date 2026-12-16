import UIKit
#if canImport(SpotifyiOS)
import SpotifyiOS
#endif

struct SpotifyItem: Identifiable, Hashable {
    let id: String        // URI de Spotify (spotify:playlist:…)
    let title: String
    let subtitle: String
}

/// Control de Spotify mediante el Spotify iOS SDK (App Remote).
/// Importante: el audio lo reproduce la app oficial de Spotify (debe estar
/// instalada y con sesión iniciada); esta app solo la controla.
/// Si el SDK no está añadido al proyecto, la app compila igual y la pestaña
/// de Spotify muestra instrucciones.
final class SpotifyController: NSObject, ObservableObject {
    static let shared = SpotifyController()

    // Créalo en https://developer.spotify.com/dashboard
    static let clientID = "PON_AQUI_TU_CLIENT_ID"
    static let redirectURL = URL(string: "multiplay://spotify-callback")!

    @Published private(set) var isConnected = false
    @Published private(set) var trackName = ""
    @Published private(set) var artistName = ""
    @Published private(set) var isPaused = true
    @Published private(set) var artwork: UIImage?
    @Published private(set) var recommended: [SpotifyItem] = []
    @Published private(set) var lastError: String?

    static var isSDKAvailable: Bool {
        #if canImport(SpotifyiOS)
        return true
        #else
        return false
        #endif
    }

    private override init() { super.init() }

    #if canImport(SpotifyiOS)
    private lazy var appRemote: SPTAppRemote = {
        let config = SPTConfiguration(clientID: Self.clientID, redirectURL: Self.redirectURL)
        let remote = SPTAppRemote(configuration: config, logLevel: .error)
        remote.delegate = self
        return remote
    }()

    private var accessToken: String? {
        get { UserDefaults.standard.string(forKey: "spotifyToken") }
        set { UserDefaults.standard.set(newValue, forKey: "spotifyToken") }
    }

    private var player: SPTAppRemotePlayerAPI? { isConnected ? appRemote.playerAPI : nil }
    #endif

    // MARK: - Conexión

    func connect() {
        #if canImport(SpotifyiOS)
        if let token = accessToken {
            appRemote.connectionParameters.accessToken = token
            appRemote.connect()
        } else {
            // Abre la app de Spotify para autorizar y vuelve con multiplay://spotify-callback
            appRemote.authorizeAndPlayURI("")
        }
        #endif
    }

    /// Llamado desde .onOpenURL al volver de Spotify.
    func handle(url: URL) -> Bool {
        #if canImport(SpotifyiOS)
        guard url.scheme == Self.redirectURL.scheme else { return false }
        let params = appRemote.authorizationParameters(from: url)
        if let token = params?[SPTAppRemoteAccessTokenKey] {
            accessToken = token
            appRemote.connectionParameters.accessToken = token
            appRemote.connect()
        } else if let message = params?[SPTAppRemoteErrorDescriptionKey] {
            lastError = message
        }
        return true
        #else
        return false
        #endif
    }

    // MARK: - Controles

    func resume() {
        #if canImport(SpotifyiOS)
        AudioRouter.shared.activate(.spotify)
        player?.resume(nil)
        #endif
    }

    func pause() {
        #if canImport(SpotifyiOS)
        guard !isPaused else { return }
        player?.pause(nil)
        #endif
    }

    func next() {
        #if canImport(SpotifyiOS)
        player?.skip(toNext: nil)
        #endif
    }

    func previous() {
        #if canImport(SpotifyiOS)
        player?.skip(toPrevious: nil)
        #endif
    }

    func seek(to seconds: Double) {
        #if canImport(SpotifyiOS)
        player?.seek(toPosition: Int(seconds * 1000), callback: nil)
        #endif
    }

    func play(_ item: SpotifyItem) {
        #if canImport(SpotifyiOS)
        AudioRouter.shared.activate(.spotify)
        player?.play(item.id, callback: nil)
        #endif
    }

    func refreshRecommended() {
        #if canImport(SpotifyiOS)
        guard isConnected else { return }
        appRemote.contentAPI?.fetchRecommendedContentItems(forType: SPTAppRemoteContentTypeDefault,
                                                           flattenContainers: true) { [weak self] result, _ in
            let items = (result as? [SPTAppRemoteContentItem]) ?? []
            let mapped = items.filter { $0.isPlayable }.map {
                SpotifyItem(id: $0.uri, title: $0.title ?? "Sin título", subtitle: $0.subtitle ?? "")
            }
            DispatchQueue.main.async { self?.recommended = mapped }
        }
        #endif
    }
}

#if canImport(SpotifyiOS)
extension SpotifyController: SPTAppRemoteDelegate, SPTAppRemotePlayerStateDelegate {
    func appRemoteDidEstablishConnection(_ appRemote: SPTAppRemote) {
        DispatchQueue.main.async {
            self.isConnected = true
            self.lastError = nil
            appRemote.playerAPI?.delegate = self
            appRemote.playerAPI?.subscribe(toPlayerState: nil)
            self.refreshRecommended()
        }
    }

    func appRemote(_ appRemote: SPTAppRemote, didFailConnectionAttemptWithError error: Error?) {
        DispatchQueue.main.async {
            self.accessToken = nil   // el token pudo caducar (dura 1 h): se volverá a autorizar
            self.isConnected = false
            self.lastError = error?.localizedDescription ?? "No se pudo conectar con Spotify"
        }
    }

    func appRemote(_ appRemote: SPTAppRemote, didDisconnectWithError error: Error?) {
        DispatchQueue.main.async { self.isConnected = false }
    }

    func playerStateDidChange(_ playerState: SPTAppRemotePlayerState) {
        DispatchQueue.main.async {
            self.trackName = playerState.track.name
            self.artistName = playerState.track.artist.name
            self.isPaused = playerState.isPaused
            if !playerState.isPaused { AudioRouter.shared.activate(.spotify) }
        }
        appRemote.imageAPI?.fetchImage(forItem: playerState.track, with: CGSize(width: 300, height: 300)) { [weak self] image, _ in
            DispatchQueue.main.async { self?.artwork = image as? UIImage }
        }
    }
}
#endif
