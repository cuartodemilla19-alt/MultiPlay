import CarPlay
import Combine
import UIKit

/// Interfaz de CarPlay con cuatro pestañas:
/// · Para ti: tu mezcla y sugerencias según tus gustos.
/// · Buscar: por voz (micrófono del coche), búsquedas recientes y estilos.
/// · Biblioteca: Me gusta, tus listas, lo que más escuchas y lo reciente.
/// · Tu música: canciones guardadas.
/// Y la pantalla «Ahora suena» con Me gusta, aleatorio y repetir.
/// (Apple no permite teclado en CarPlay para apps de música: se busca hablando o con un toque.)
/// Necesita el permiso de CarPlay de Apple en la firma; sin él, Prisma suena igual en el coche y
/// se controla desde «Ahora suena» y el volante.
/// ¿Está la app en la pantalla del coche? (Para el registro y para ser más insistente al arrancar.)
enum CarPlayStatus {
    static var connected = false
}

final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private var cancellables = Set<AnyCancellable>()

    let forYouTemplate = CPListTemplate(title: "Para ti", sections: [])
    let searchTemplate = CPListTemplate(title: "Buscar", sections: [])
    let libraryTemplate = CPListTemplate(title: "Biblioteca", sections: [])
    let musicTemplate = CPListTemplate(title: "Tu música", sections: [])

    /// Como mucho tantas filas por lista (CarPlay limita y conducir pide listas cortas).
    static var rowLimit: Int { min(CPListTemplate.maximumItemCount, 60) }

    static let moods: [(title: String, icon: String)] = [
        ("Éxitos del momento", "flame.fill"), ("Música para conducir", "car.fill"), ("Reggaetón", "speaker.wave.3.fill"),
        ("Pop en español", "sparkles"), ("Rock clásico", "guitars.fill"), ("Baladas", "heart.fill"),
        ("Electrónica", "waveform"), ("Salsa", "music.quarternote.3")
    ]

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController
        CarPlayStatus.connected = true
        Log.add("CarPlay conectado\(YouTubePlayer.context)")
        // Si la app arrancó desde el coche con el iPhone bloqueado no hay ventana de la app:
        // el reproductor de YouTube necesita una para cargar y sonar.
        YouTubePlayer.shared.ensureHosted()
        forYouTemplate.tabImage = UIImage(systemName: "sparkles")
        searchTemplate.tabImage = UIImage(systemName: "magnifyingglass")
        libraryTemplate.tabImage = UIImage(systemName: "heart.fill")
        musicTemplate.tabImage = UIImage(systemName: "music.note")
        forYouTemplate.emptyViewTitleVariants = ["Aún no hay sugerencias"]
        forYouTemplate.emptyViewSubtitleVariants = ["Escucha música y marca ♥ para recibirlas"]
        musicTemplate.emptyViewTitleVariants = ["Sin música guardada"]
        musicTemplate.emptyViewSubtitleVariants = ["Importa canciones desde el iPhone"]

        let tabs = CPTabBarTemplate(templates: [forYouTemplate, searchTemplate, libraryTemplate, musicTemplate])
        interfaceController.setRootTemplate(tabs, animated: false, completion: nil)
        observe()
        refresh()
        updateNowPlayingButtons()
        AudioSessionSetup.activate()
        ForYou.shared.refreshIfStale()
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        CarPlayStatus.connected = false
        Log.add("CarPlay desconectado")
        if VoiceSearch.shared.isListening { VoiceSearch.shared.cancel() }
        cancellables.removeAll()
        self.interfaceController = nil
    }

    private func observe() {
        let yt = YouTubeLibrary.shared
        let local = LocalLibrary.shared
        Publishers.MergeMany([
            yt.$recent.map { _ in () }.eraseToAnyPublisher(),
            yt.$favorites.map { _ in () }.eraseToAnyPublisher(),
            local.$imported.map { _ in () }.eraseToAnyPublisher(),
            local.$device.map { _ in () }.eraseToAnyPublisher(),
            LocalLikes.shared.$ids.map { _ in () }.eraseToAnyPublisher(),
            ForYou.shared.$mix.map { _ in () }.eraseToAnyPublisher(),
            ForYou.shared.$shelves.map { _ in () }.eraseToAnyPublisher(),
            SearchHistory.shared.$searches.map { _ in () }.eraseToAnyPublisher(),
            PlaylistStore.shared.$lists.map { _ in () }.eraseToAnyPublisher(),
            YouTubePlayer.shared.$index.map { _ in () }.eraseToAnyPublisher(),
            LocalPlayer.shared.$index.map { _ in () }.eraseToAnyPublisher(),
            Activity.shared.$source.map { _ in () }.eraseToAnyPublisher()
        ])
        .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
        .sink { [weak self] in
            self?.refresh()
            self?.updateNowPlayingButtons()
        }
        .store(in: &cancellables)
    }

    func refresh() {
        forYouTemplate.updateSections(forYouSections())
        searchTemplate.updateSections(searchSections())
        libraryTemplate.updateSections(librarySections())
        musicTemplate.updateSections(musicSections())
    }

    // MARK: - Para ti

    func forYouSections() -> [CPListSection] {
        let forYou = ForYou.shared
        let yt = YouTubeLibrary.shared
        var sections: [CPListSection] = []
        var quick: [CPListItem] = []
        if YouTubePlayer.shared.current != nil || LocalPlayer.shared.current != nil {
            quick.append(item("Ahora suena", nil, "waveform") { [weak self] in self?.showNowPlaying() })
        }
        let dj = DJ.shared
        if dj.hasTaste {
            let detail = dj.isOn ? "Pinchando: \(dj.mood.title)" : "Según lo que te gusta y escuchas"
            quick.append(item("DJ", detail, "dot.radiowaves.left.and.right") { [weak self] in
                if !dj.isOn { Task { await dj.start() } }
                self?.showNowPlaying()
            })
        }
        if !forYou.mix.isEmpty {
            quick.append(item("Tu mezcla", "\(forYou.mix.count) canciones nuevas para ti", "sparkles") { [weak self] in
                YouTubePlayer.shared.play(forYou.mix, startAt: 0)
                self?.showNowPlaying()
            })
        }
        if !yt.favorites.isEmpty {
            quick.append(item("Me gusta en aleatorio", songCount(yt.favorites.count), "shuffle") { [weak self] in
                YouTubePlayer.shared.play(yt.favorites.shuffled(), startAt: 0)
                self?.showNowPlaying()
            })
        }
        if !quick.isEmpty { sections.append(CPListSection(items: quick)) }
        for shelf in forYou.shelves.prefix(3) {
            sections.append(CPListSection(items: youtubeRows(Array(shelf.songs.prefix(8))),
                                          header: shelf.title, sectionIndexTitle: nil))
        }
        if !yt.recent.isEmpty {
            sections.append(CPListSection(items: youtubeRows(Array(yt.recent.prefix(10))),
                                          header: "Recientes", sectionIndexTitle: nil))
        }
        return Array(sections.prefix(CPListTemplate.maximumSectionCount))
    }

    // MARK: - Buscar

    func searchSections() -> [CPListSection] {
        let voice = item("Buscar con la voz", "Di una canción, un artista o un estilo", "mic.fill") { [weak self] in
            self?.startVoiceSearch()
        }
        var sections = [CPListSection(items: [voice])]
        let recent = SearchHistory.shared.searches.prefix(6).map { text in
            item(text, nil, "clock.arrow.circlepath") { [weak self] in self?.runSearch(text, playFirst: false) }
        }
        if !recent.isEmpty {
            sections.append(CPListSection(items: Array(recent), header: "Búsquedas recientes", sectionIndexTitle: nil))
        }
        let moods = Self.moods.map { mood in
            item(mood.title, nil, mood.icon) { [weak self] in self?.runSearch(mood.title, playFirst: false) }
        }
        sections.append(CPListSection(items: moods, header: "Explorar", sectionIndexTitle: nil))
        return sections
    }

    /// Escucha por el micrófono del coche, busca y pone lo encontrado.
    func startVoiceSearch() {
        guard let ic = interfaceController else { return }
        let cancel = CPAlertAction(title: "Cancelar", style: .cancel) { _ in
            VoiceSearch.shared.cancel()
        }
        let alert = CPAlertTemplate(titleVariants: ["Te escucho… di una canción o un artista", "Te escucho…"], actions: [cancel])
        ic.presentTemplate(alert, animated: true, completion: nil)
        VoiceSearch.shared.listen { [weak self] text in
            guard let self, let ic = self.interfaceController else { return }
            ic.dismissTemplate(animated: true, completion: nil)
            if let text {
                self.runSearch(text, playFirst: true)
            } else if case .failed(let message) = VoiceSearch.shared.state {
                let ok = CPAlertAction(title: "Vale", style: .default) { _ in ic.dismissTemplate(animated: true, completion: nil) }
                ic.presentTemplate(CPAlertTemplate(titleVariants: [message, "No pude escuchar"], actions: [ok]),
                                   animated: true, completion: nil)
            }
        }
    }

    /// Lista de resultados. Con `playFirst` (búsqueda por voz) empieza a sonar al momento.
    func runSearch(_ text: String, playFirst: Bool) {
        let results = CPListTemplate(title: text, sections: [CPListSection(items: [CPListItem(text: "Buscando…", detailText: nil)])])
        interfaceController?.pushTemplate(results, animated: true, completion: nil)
        VoiceSearch.shared.search(text, play: playFirst) { [weak self] found in
            guard let self else { return }
            if found.isEmpty {
                results.updateSections([CPListSection(items: [CPListItem(text: "Sin resultados para «\(text)»", detailText: nil)])])
                return
            }
            let shuffle = self.item("Aleatorio", songCount(found.count), "shuffle") { [weak self] in
                YouTubePlayer.shared.play(found.shuffled(), startAt: 0)
                self?.showNowPlaying()
            }
            results.updateSections([CPListSection(items: [shuffle]), CPListSection(items: self.youtubeRows(found))])
            if playFirst { self.showNowPlaying() }
        }
    }

    // MARK: - Biblioteca

    func librarySections() -> [CPListSection] {
        let yt = YouTubeLibrary.shared
        var main: [CPListItem] = []
        main.append(drill("Me gusta", songCount(yt.favorites.count), "heart.fill", songs: yt.favorites))
        let top = ListeningStats.shared.topSongs
        if !top.isEmpty { main.append(drill("Lo que más escuchas", songCount(top.count), "chart.bar.fill", songs: top)) }
        if !yt.recent.isEmpty {
            main.append(drill("Escuchado recientemente", songCount(yt.recent.count), "clock.fill", songs: yt.recent))
        }
        var sections = [CPListSection(items: main)]
        let lists = PlaylistStore.shared.lists.prefix(Self.rowLimit).map { list in
            drill(list.name, songCount(list.songs.count), "music.note.list", songs: list.songs, radio: false)
        }
        if !lists.isEmpty {
            sections.append(CPListSection(items: Array(lists), header: "Tus listas", sectionIndexTitle: nil))
        }
        return sections
    }

    /// Fila que abre una lista de canciones.
    private func drill(_ title: String, _ detail: String, _ symbol: String, songs: [YouTubeSong], radio: Bool = true) -> CPListItem {
        let row = CPListItem(text: title, detailText: detail, image: UIImage(systemName: symbol))
        row.accessoryType = .disclosureIndicator
        row.handler = { [weak self] _, done in
            self?.pushSongs(title, songs, radio: radio)
            done()
        }
        return row
    }

    private func pushSongs(_ title: String, _ songs: [YouTubeSong], radio: Bool) {
        var sections: [CPListSection] = []
        if songs.count > 1 {
            let shuffle = item("Aleatorio", songCount(songs.count), "shuffle") { [weak self] in
                YouTubePlayer.shared.play(songs.shuffled(), startAt: 0, radio: radio)
                self?.showNowPlaying()
            }
            sections.append(CPListSection(items: [shuffle]))
        }
        sections.append(CPListSection(items: youtubeRows(songs, radio: radio)))
        let template = CPListTemplate(title: title, sections: sections)
        template.emptyViewTitleVariants = ["Vacía"]
        interfaceController?.pushTemplate(template, animated: true, completion: nil)
    }

    /// Filas de YouTube: al tocar una suena la lista desde ahí.
    func youtubeRows(_ songs: [YouTubeSong], radio: Bool = true) -> [CPListItem] {
        let list = Array(songs.prefix(Self.rowLimit))
        let playing = Activity.shared.source == .youtube ? YouTubePlayer.shared.current?.id : nil
        let library = YouTubeLibrary.shared
        return list.enumerated().map { i, song in
            let liked = library.isFavorite(song)
            let detail = (liked ? "♥ " : "") + (song.artist.isEmpty ? "Unlimited" : song.artist)
            let row = CPListItem(text: song.title, detailText: detail, image: UIImage(systemName: "music.note"))
            row.isPlaying = song.id == playing
            row.handler = { [weak self] _, done in
                YouTubePlayer.shared.play(list, startAt: i, radio: radio)
                self?.showNowPlaying()
                done()
            }
            if let url = song.thumbnailURL {
                Task { @MainActor in
                    if let image = await RemoteImages.shared.image(for: url) { row.setImage(image) }
                }
            }
            return row
        }
    }

    // MARK: - Tu música

    func musicSections() -> [CPListSection] {
        let songs = LocalLibrary.shared.songs.filter(\.isPlayable)
        guard !songs.isEmpty else { return [] }
        var quick = [item("Aleatorio", songCount(songs.count), "shuffle") { [weak self] in
            LocalPlayer.shared.play(songs, startAt: Int.random(in: 0..<songs.count), shuffled: true)
            self?.showNowPlaying()
        }]
        let liked = songs.filter { LocalLikes.shared.ids.contains($0.id) }
        if !liked.isEmpty {
            quick.append(item("Me gusta", songCount(liked.count), "heart.fill") { [weak self] in
                LocalPlayer.shared.play(liked, startAt: 0, shuffled: true)
                self?.showNowPlaying()
            })
        }
        let albums = AlbumIndex.local(songs)
        if albums.count > 1 {
            let row = CPListItem(text: "Álbumes", detailText: "\(albums.count) álbumes", image: UIImage(systemName: "square.stack.fill"))
            row.accessoryType = .disclosureIndicator
            row.handler = { [weak self] _, done in
                self?.pushAlbums(albums)
                done()
            }
            quick.append(row)
        }
        return [CPListSection(items: quick),
                CPListSection(items: localRows(songs), header: "Canciones", sectionIndexTitle: nil)]
    }

    /// Álbumes con su carátula; al tocar uno se ven sus canciones.
    func albumRows(_ albums: [Album]) -> [CPListItem] {
        albums.prefix(Self.rowLimit).map { album in
            let row = CPListItem(text: album.title, detailText: "\(album.artist) · \(songCount(album.count))",
                                 image: UIImage(systemName: "square.stack"))
            row.accessoryType = .disclosureIndicator
            row.handler = { [weak self] _, done in
                guard let self else { return done() }
                let shuffle = self.item("Aleatorio", songCount(album.count), "shuffle") { [weak self] in
                    album.play(shuffled: true)
                    self?.showNowPlaying()
                }
                let template = CPListTemplate(title: album.title,
                                              sections: [CPListSection(items: [shuffle]),
                                                         CPListSection(items: self.localRows(album.local))])
                self.interfaceController?.pushTemplate(template, animated: true, completion: nil)
                done()
            }
            if case .song(let first) = album.cover {
                Task { @MainActor in
                    if let image = await ArtworkLoader.shared.image(for: first) { row.setImage(image) }
                }
            }
            return row
        }
    }

    private func pushAlbums(_ albums: [Album]) {
        let template = CPListTemplate(title: "Álbumes", sections: [CPListSection(items: albumRows(albums))])
        interfaceController?.pushTemplate(template, animated: true, completion: nil)
    }

    func localRows(_ songs: [Song]) -> [CPListItem] {
        let list = Array(songs.prefix(Self.rowLimit))
        let playing = Activity.shared.source == .local ? LocalPlayer.shared.current?.id : nil
        return list.enumerated().map { i, song in
            let liked = LocalLikes.shared.ids.contains(song.id)
            let row = CPListItem(text: song.title, detailText: (liked ? "♥ " : "") + song.artist,
                                 image: UIImage(systemName: song.isImported ? "doc.fill" : "iphone"))
            row.isPlaying = song.id == playing
            row.handler = { [weak self] _, done in
                LocalPlayer.shared.play(list, startAt: i)
                self?.showNowPlaying()
                done()
            }
            return row
        }
    }

    // MARK: - Ahora suena

    /// ¿Me gusta la canción que suena?
    static var currentIsLiked: Bool {
        Activity.shared.source == .local ? LocalPlayer.shared.isLiked : YouTubePlayer.shared.isLiked
    }

    static func toggleCurrentLike() {
        if Activity.shared.source == .local { LocalPlayer.shared.toggleLike() } else { YouTubePlayer.shared.toggleLike() }
    }

    func updateNowPlayingButtons() {
        let liked = Self.currentIsLiked
        let image = UIImage(systemName: liked ? "heart.fill" : "heart") ?? UIImage()
        let heart = CPNowPlayingImageButton(image: image) { [weak self] _ in
            Self.toggleCurrentLike()
            self?.updateNowPlayingButtons()
        }
        let shuffle = CPNowPlayingShuffleButton { _ in
            if Activity.shared.source == .local { LocalPlayer.shared.toggleShuffle() } else { YouTubePlayer.shared.toggleShuffle() }
        }
        let repeatButton = CPNowPlayingRepeatButton { _ in
            if Activity.shared.source == .local { LocalPlayer.shared.cycleRepeat() } else { YouTubePlayer.shared.cycleRepeat() }
        }
        CPNowPlayingTemplate.shared.updateNowPlayingButtons([heart, shuffle, repeatButton])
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
