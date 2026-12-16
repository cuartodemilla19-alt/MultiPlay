import CarPlay
import Combine
import UIKit

/// Interfaz de CarPlay: Para ti (Me gusta, recientes, iPhone), Playlists, Radio y Spotify,
/// más la pantalla "Ahora suena" del sistema.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private var cancellables = Set<AnyCancellable>()
    fileprivate var cancellablesForHeart = Set<AnyCancellable>()

    private let homeTemplate = CPListTemplate(title: "Para ti", sections: [])
    private let playlistsTemplate = CPListTemplate(title: "Playlists", sections: [])
    private let radioTemplate = CPListTemplate(title: "Radio", sections: [])
    private let spotifyTemplate = CPListTemplate(title: "Spotify", sections: [])
    private var popularRadios: [MediaItem] = []

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController

        homeTemplate.tabImage = UIImage(systemName: "house.fill")
        playlistsTemplate.tabImage = UIImage(systemName: "music.note.list")
        radioTemplate.tabImage = UIImage(systemName: "antenna.radiowaves.left.and.right")
        spotifyTemplate.tabImage = UIImage(systemName: "dot.radiowaves.left.and.right")
        playlistsTemplate.emptyViewTitleVariants = ["Sin playlists"]
        playlistsTemplate.emptyViewSubtitleVariants = ["Crea playlists en el iPhone"]

        let tabs = CPTabBarTemplate(templates: [homeTemplate, playlistsTemplate, radioTemplate, spotifyTemplate])
        interfaceController.setRootTemplate(tabs, animated: false, completion: nil)
        setupNowPlayingButtons()

        let user = UserLibrary.shared
        let library = LibraryStore.shared
        let player = Player.shared
        Publishers.MergeMany([
            user.$liked.map { _ in () }.eraseToAnyPublisher(),
            user.$recent.map { _ in () }.eraseToAnyPublisher(),
            user.$playlists.map { _ in () }.eraseToAnyPublisher(),
            library.$deviceTracks.map { _ in () }.eraseToAnyPublisher(),
            library.$tracks.map { _ in () }.eraseToAnyPublisher(),
            player.$index.map { _ in () }.eraseToAnyPublisher(),
            player.$queue.map { _ in () }.eraseToAnyPublisher(),
            YouTubeController.shared.$favorites.map { _ in () }.eraseToAnyPublisher()
        ])
        .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
        .sink { [weak self] in
            self?.refreshHome()
            self?.refreshPlaylists()
            self?.refreshRadio()
        }
        .store(in: &cancellables)

        let sp = SpotifyController.shared
        Publishers.Merge3(sp.$isConnected.map { _ in () },
                          sp.$recommended.map { _ in () },
                          sp.$trackName.removeDuplicates().map { _ in () })
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] in self?.refreshSpotify() }
            .store(in: &cancellables)

        refreshHome()
        refreshPlaylists()
        refreshRadio()
        refreshSpotify()

        Task { @MainActor [weak self] in
            let radios = (try? await RadioBrowser.popular()) ?? []
            guard let self else { return }
            self.popularRadios = radios
            self.refreshRadio()
        }
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        cancellables.removeAll()
        self.interfaceController = nil
    }

    // MARK: - Para ti

    private func refreshHome() {
        let user = UserLibrary.shared
        let tracks = MediaItem.list(LibraryStore.shared.allTracks)

        var quick: [CPListItem] = []
        if !user.liked.isEmpty {
            quick.append(item("Me gusta (aleatorio)", Theme.songs(user.liked.count), "heart.fill") { [weak self] in
                Player.shared.play(user.liked, from: "Canciones que te gustan", shuffled: true)
                self?.showNowPlaying()
            })
        }
        if !tracks.isEmpty {
            quick.append(item("Música del iPhone (aleatorio)", Theme.songs(tracks.count), "iphone") { [weak self] in
                Player.shared.play(tracks, from: "Música del iPhone", shuffled: true)
                self?.showNowPlaying()
            })
        }
        if let current = Player.shared.current, !current.isLive {
            quick.append(item("Radio de «\(current.title)»", "Canciones parecidas", "dot.radiowaves.left.and.right") { [weak self] in
                Player.shared.startRadio(from: current)
                self?.showNowPlaying()
            })
        }

        var sections: [CPListSection] = []
        if !quick.isEmpty { sections.append(CPListSection(items: quick)) }
        if !user.recent.isEmpty {
            sections.append(CPListSection(items: rows(user.recent, from: "Escuchado recientemente"),
                                          header: "Recientes", sectionIndexTitle: nil))
        }
        if !user.liked.isEmpty {
            sections.append(CPListSection(items: rows(user.liked, from: "Canciones que te gustan"),
                                          header: "Me gusta", sectionIndexTitle: nil))
        }
        let fromYouTube = user.youtubeHistory(limit: 20)
        if !fromYouTube.isEmpty {
            sections.append(CPListSection(items: rows(fromYouTube, from: "Desde YouTube"),
                                          header: "Desde YouTube", sectionIndexTitle: nil))
        }
        let favs = YouTubeController.shared.favorites.prefix(12).map { fav in
            item(fav.title, "Navegador de YouTube", "star.fill") { [weak self] in
                YouTubeController.shared.load(urlString: fav.url, autoplay: true)
                self?.showNowPlaying()
            }
        }
        if !favs.isEmpty {
            sections.append(CPListSection(items: Array(favs), header: "Favoritos de YouTube", sectionIndexTitle: nil))
        }
        if sections.isEmpty {
            let hint = CPListItem(text: "Aún no hay música",
                                  detailText: "Busca canciones en el iPhone y márcalas con Me gusta")
            sections.append(CPListSection(items: [hint]))
        }
        homeTemplate.updateSections(sections)
    }

    // MARK: - Playlists

    private func refreshPlaylists() {
        let lists = UserLibrary.shared.playlists.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            return a.updated > b.updated
        }
        let rows = lists.prefix(CPListTemplate.maximumItemCount).map { list -> CPListItem in
            let row = CPListItem(text: list.name, detailText: Theme.songs(list.items.count),
                                 image: UIImage(systemName: list.pinned ? "pin.fill" : "music.note.list"))
            row.accessoryType = .disclosureIndicator
            row.handler = { [weak self] _, done in
                self?.openPlaylist(list.id)
                done()
            }
            return row
        }
        playlistsTemplate.updateSections(rows.isEmpty ? [] : [CPListSection(items: Array(rows))])
    }

    private func openPlaylist(_ id: UUID) {
        guard let list = UserLibrary.shared.playlist(id), let ic = interfaceController else { return }
        var sections: [CPListSection] = []
        if !list.items.isEmpty {
            let actions = [
                item("Reproducir", nil, "play.fill") { [weak self] in
                    Player.shared.play(list.items, from: list.name, shuffled: false)
                    self?.showNowPlaying()
                },
                item("Aleatorio", nil, "shuffle") { [weak self] in
                    Player.shared.play(list.items, from: list.name, shuffled: true)
                    self?.showNowPlaying()
                }
            ]
            sections.append(CPListSection(items: actions))
            sections.append(CPListSection(items: rows(list.items, from: list.name), header: "Canciones", sectionIndexTitle: nil))
        }
        let template = CPListTemplate(title: list.name, sections: sections)
        template.emptyViewTitleVariants = ["Playlist vacía"]
        ic.pushTemplate(template, animated: true, completion: nil)
    }

    // MARK: - Radio

    private func refreshRadio() {
        let user = UserLibrary.shared
        let saved = user.liked.filter { $0.kind == .radio }
        let recent = user.recent.filter { $0.kind == .radio && !saved.contains($0) }
        var sections: [CPListSection] = []
        if !saved.isEmpty {
            sections.append(CPListSection(items: rows(saved, from: "Tus emisoras"), header: "Tus emisoras", sectionIndexTitle: nil))
        }
        if !recent.isEmpty {
            sections.append(CPListSection(items: rows(Array(recent.prefix(10)), from: "Radio"),
                                          header: "Escuchadas hace poco", sectionIndexTitle: nil))
        }
        if !popularRadios.isEmpty {
            sections.append(CPListSection(items: rows(popularRadios, from: "Radios populares"),
                                          header: "Populares", sectionIndexTitle: nil))
        }
        if sections.isEmpty {
            sections.append(CPListSection(items: [CPListItem(text: "Cargando emisoras…", detailText: nil)]))
        }
        radioTemplate.updateSections(sections)
    }

    // MARK: - Spotify

    private func refreshSpotify() {
        let sp = SpotifyController.shared
        guard sp.isConnected else {
            let hint = CPListItem(text: "Spotify no conectado",
                                  detailText: "Abre MultiPlay en el iPhone y pulsa Conectar")
            spotifyTemplate.updateSections([CPListSection(items: [hint])])
            return
        }
        let controls = [
            item("Reproducir / Pausar", sp.trackName.isEmpty ? nil : "\(sp.trackName) · \(sp.artistName)", "playpause.fill") {
                sp.isPaused ? sp.resume() : sp.pause()
            },
            item("Siguiente", nil, "forward.end.fill") { sp.next() },
            item("Anterior", nil, "backward.end.fill") { sp.previous() }
        ]
        let recs = sp.recommended.prefix(CPListTemplate.maximumItemCount).map { rec in
            item(rec.title, rec.subtitle, "music.note") { sp.play(rec) }
        }
        var sections = [CPListSection(items: controls, header: "Controles", sectionIndexTitle: nil)]
        if !recs.isEmpty { sections.append(CPListSection(items: Array(recs), header: "Para ti", sectionIndexTitle: nil)) }
        spotifyTemplate.updateSections(sections)
    }

    // MARK: - Utilidades

    /// Filas de canciones: al tocar una se reproduce la lista desde ahí.
    private func rows(_ items: [MediaItem], from source: String) -> [CPListItem] {
        let current = AudioRouter.shared.active == .player ? Player.shared.current?.id : nil
        let limited = Array(items.prefix(min(CPListTemplate.maximumItemCount, 40)))
        return limited.enumerated().map { i, media -> CPListItem in
            let row = CPListItem(text: media.title,
                                 detailText: media.artist.isEmpty ? media.kind.label : media.artist,
                                 image: UIImage(systemName: media.kind.icon))
            row.isPlaying = media.id == current
            row.handler = { [weak self] _, done in
                Player.shared.play(items, startAt: i, from: source)
                self?.showNowPlaying()
                done()
            }
            return row
        }
    }

    private func item(_ text: String, _ detail: String?, _ symbol: String, action: @escaping () -> Void) -> CPListItem {
        let row = CPListItem(text: text, detailText: detail, image: UIImage(systemName: symbol))
        row.handler = { _, done in
            action()
            done()
        }
        return row
    }

    private func showNowPlaying() {
        guard let ic = interfaceController, ic.topTemplate !== CPNowPlayingTemplate.shared else { return }
        ic.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
    }
}

// MARK: - Corazón en "Ahora suena"

extension CarPlaySceneDelegate {
    /// Botón de "Me gusta" en la pantalla "Ahora suena" de CarPlay.
    func setupNowPlayingButtons() {
        refreshHeart()
        NotificationCenter.default.publisher(for: .nowPlayingLikeChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshHeart() }
            .store(in: &cancellablesForHeart)
    }

    private func refreshHeart() {
        let liked = AudioRouter.shared.currentItem.map { UserLibrary.shared.isLiked($0) } ?? false
        let image = UIImage(systemName: liked ? "heart.fill" : "heart") ?? UIImage()
        let heart = CPNowPlayingImageButton(image: image) { _ in
            guard let item = AudioRouter.shared.currentItem else { return }
            UserLibrary.shared.toggleLike(item)
        }
        CPNowPlayingTemplate.shared.updateNowPlayingButtons([heart])
    }
}
