import CarPlay
import Combine
import UIKit

/// Interfaz de CarPlay: pestañas Biblioteca, YouTube y Spotify + pantalla "Ahora suena".
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private var cancellables = Set<AnyCancellable>()

    private let libraryTemplate = CPListTemplate(title: "Biblioteca", sections: [])
    private let youtubeTemplate = CPListTemplate(title: "YouTube", sections: [])
    private let spotifyTemplate = CPListTemplate(title: "Spotify", sections: [])

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController

        libraryTemplate.tabImage = UIImage(systemName: "music.note.list")
        youtubeTemplate.tabImage = UIImage(systemName: "play.rectangle.fill")
        spotifyTemplate.tabImage = UIImage(systemName: "dot.radiowaves.left.and.right")
        libraryTemplate.emptyViewTitleVariants = ["Sin canciones"]
        libraryTemplate.emptyViewSubtitleVariants = ["Importa música desde la app en el iPhone"]

        let tabs = CPTabBarTemplate(templates: [libraryTemplate, youtubeTemplate, spotifyTemplate])
        interfaceController.setRootTemplate(tabs, animated: false, completion: nil)

        let library = LibraryStore.shared
        let local = LocalPlayer.shared
        Publishers.Merge3(library.$tracks.map { _ in () },
                          library.$deviceTracks.map { _ in () },
                          local.$index.map { _ in () })
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] in self?.refreshLibrary() }
            .store(in: &cancellables)

        let yt = YouTubeController.shared
        Publishers.Merge5(yt.$favorites.map { _ in () },
                          yt.$liked.map { _ in () },
                          yt.$recent.map { _ in () },
                          yt.$title.removeDuplicates().map { _ in () },
                          yt.$isPlaying.removeDuplicates().map { _ in () })
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] in self?.refreshYouTube() }
            .store(in: &cancellables)

        let sp = SpotifyController.shared
        Publishers.Merge3(sp.$isConnected.map { _ in () },
                          sp.$recommended.map { _ in () },
                          sp.$trackName.removeDuplicates().map { _ in () })
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] in self?.refreshSpotify() }
            .store(in: &cancellables)

        refreshLibrary()
        refreshYouTube()
        refreshSpotify()
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        cancellables.removeAll()
        self.interfaceController = nil
    }

    // MARK: - Biblioteca

    private func refreshLibrary() {
        let tracks = LibraryStore.shared.allTracks
        let current = LocalPlayer.shared.current
        let limit = CPListTemplate.maximumItemCount

        let shuffle = item("Aleatorio", "\(tracks.count) canciones", "shuffle") { [weak self] in
            guard !tracks.isEmpty else { return }
            LocalPlayer.shared.play(queue: tracks.shuffled(), startAt: 0)
            self?.showNowPlaying()
        }

        let rows: [CPListItem] = tracks.prefix(limit).enumerated().map { i, track in
            let row = CPListItem(text: track.title, detailText: track.artist)
            row.isPlaying = (track == current)
            row.handler = { [weak self] _, done in
                LocalPlayer.shared.play(queue: tracks, startAt: i)
                self?.showNowPlaying()
                done()
            }
            return row
        }

        var sections = [CPListSection(items: [shuffle])]
        if !rows.isEmpty { sections.append(CPListSection(items: rows, header: "Canciones", sectionIndexTitle: nil)) }
        libraryTemplate.updateSections(tracks.isEmpty ? [] : sections)
    }

    // MARK: - YouTube

    private func refreshYouTube() {
        let yt = YouTubeController.shared
        let nowTitle = yt.title.isEmpty ? "Nada en reproducción" : yt.title

        let controls = [
            item(yt.isPlaying ? "Pausar" : "Reproducir", nowTitle, yt.isPlaying ? "pause.fill" : "play.fill") { [weak self] in
                let wasPlaying = yt.isPlaying
                yt.togglePlayPause()
                if !wasPlaying { self?.showNowPlaying() }
            },
            item("Siguiente", nil, "forward.end.fill") { yt.next() },
            item("Anterior", nil, "backward.end.fill") { yt.previous() }
        ]

        let limit = CPListTemplate.maximumItemCount
        func songItems(_ songs: [YouTubeSong], from source: String) -> [CPListItem] {
            songs.prefix(limit).enumerated().map { (i, song) -> CPListItem in
                let row = CPListItem(text: song.title, detailText: song.artist,
                                     image: UIImage(systemName: "music.note"))
                row.isPlaying = (yt.current?.id == song.id)
                row.handler = { [weak self] _, done in
                    yt.play(songs, startAt: i, from: source)
                    self?.showNowPlaying()
                    done()
                }
                return row
            }
        }

        let liked = songItems(yt.liked, from: "Canciones que te gustan")
        let recent = songItems(yt.recent, from: "Escuchado recientemente")
        let favs = yt.favorites.prefix(limit).map { fav in
            item(fav.title, nil, "star.fill") { [weak self] in
                yt.load(urlString: fav.url, autoplay: true)
                self?.showNowPlaying()
            }
        }

        var sections = [CPListSection(items: controls, header: "Controles", sectionIndexTitle: nil)]
        if liked.isEmpty && recent.isEmpty && favs.isEmpty {
            let hint = CPListItem(text: "Sin canciones",
                                  detailText: "Busca canciones en el iPhone y márcalas con Me gusta")
            sections.append(CPListSection(items: [hint]))
        }
        if !liked.isEmpty { sections.append(CPListSection(items: liked, header: "Me gusta", sectionIndexTitle: nil)) }
        if !recent.isEmpty { sections.append(CPListSection(items: recent, header: "Recientes", sectionIndexTitle: nil)) }
        if !favs.isEmpty { sections.append(CPListSection(items: Array(favs), header: "Favoritos del navegador", sectionIndexTitle: nil)) }
        youtubeTemplate.updateSections(sections)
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
