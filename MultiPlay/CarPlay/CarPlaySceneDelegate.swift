import CarPlay
import Combine
import UIKit

/// Interfaz de CarPlay: «Inicio» (YouTube: favoritas y recientes), «Tu música» y la pantalla
/// «Ahora suena» del sistema, con aleatorio y repetir.
/// Necesita el permiso de CarPlay de Apple en la firma; sin él, Prisma suena igual en el coche y
/// se controla desde «Ahora suena» y el volante (pantalla bloqueada / MPNowPlayingInfoCenter).
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private var cancellables = Set<AnyCancellable>()

    let homeTemplate = CPListTemplate(title: "Inicio", sections: [])
    let musicTemplate = CPListTemplate(title: "Tu música", sections: [])

    /// Como mucho tantas filas por lista (CarPlay limita y conducir pide listas cortas).
    static var rowLimit: Int { min(CPListTemplate.maximumItemCount, 60) }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController
        Log.add("CarPlay conectado")
        homeTemplate.tabImage = UIImage(systemName: "play.rectangle.fill")
        musicTemplate.tabImage = UIImage(systemName: "music.note")
        homeTemplate.emptyViewTitleVariants = ["Aún no hay canciones"]
        homeTemplate.emptyViewSubtitleVariants = ["Busca música de YouTube en el iPhone"]
        musicTemplate.emptyViewTitleVariants = ["Sin música guardada"]
        musicTemplate.emptyViewSubtitleVariants = ["Importa canciones desde el iPhone"]

        let tabs = CPTabBarTemplate(templates: [homeTemplate, musicTemplate])
        interfaceController.setRootTemplate(tabs, animated: false, completion: nil)
        setupNowPlayingButtons()
        observe()
        refresh()
        AudioSessionSetup.activate()
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        Log.add("CarPlay desconectado")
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
            YouTubePlayer.shared.$index.map { _ in () }.eraseToAnyPublisher(),
            LocalPlayer.shared.$index.map { _ in () }.eraseToAnyPublisher(),
            Activity.shared.$source.map { _ in () }.eraseToAnyPublisher()
        ])
        .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
        .sink { [weak self] in self?.refresh() }
        .store(in: &cancellables)
    }

    func refresh() {
        homeTemplate.updateSections(homeSections())
        musicTemplate.updateSections(musicSections())
    }

    // MARK: - Inicio (YouTube)

    func homeSections() -> [CPListSection] {
        let yt = YouTubeLibrary.shared
        var sections: [CPListSection] = []
        var quick: [CPListItem] = []
        if YouTubePlayer.shared.current != nil || LocalPlayer.shared.current != nil {
            quick.append(item("Ahora suena", nil, "waveform") { [weak self] in self?.showNowPlaying() })
        }
        if !yt.favorites.isEmpty {
            quick.append(item("Favoritas en aleatorio", "\(yt.favorites.count) canciones", "shuffle") { [weak self] in
                YouTubePlayer.shared.play(yt.favorites.shuffled(), startAt: 0)
                self?.showNowPlaying()
            })
        }
        if !quick.isEmpty { sections.append(CPListSection(items: quick)) }
        if !yt.favorites.isEmpty {
            sections.append(CPListSection(items: youtubeRows(yt.favorites), header: "Favoritas", sectionIndexTitle: nil))
        }
        if !yt.recent.isEmpty {
            sections.append(CPListSection(items: youtubeRows(yt.recent), header: "Recientes", sectionIndexTitle: nil))
        }
        return Array(sections.prefix(CPListTemplate.maximumSectionCount))
    }

    /// Filas de YouTube: al tocar una suena la lista desde ahí.
    func youtubeRows(_ songs: [YouTubeSong]) -> [CPListItem] {
        let list = Array(songs.prefix(Self.rowLimit))
        let playing = Activity.shared.source == .youtube ? YouTubePlayer.shared.current?.id : nil
        return list.enumerated().map { i, song in
            let row = CPListItem(text: song.title, detailText: song.artist.isEmpty ? "YouTube" : song.artist,
                                 image: UIImage(systemName: "music.note"))
            row.isPlaying = song.id == playing
            row.handler = { [weak self] _, done in
                YouTubePlayer.shared.play(list, startAt: i)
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
        let shuffle = item("Aleatorio", "\(songs.count) canciones", "shuffle") { [weak self] in
            LocalPlayer.shared.play(songs, startAt: Int.random(in: 0..<songs.count), shuffled: true)
            self?.showNowPlaying()
        }
        return [CPListSection(items: [shuffle]),
                CPListSection(items: localRows(songs), header: "Canciones", sectionIndexTitle: nil)]
    }

    func localRows(_ songs: [Song]) -> [CPListItem] {
        let list = Array(songs.prefix(Self.rowLimit))
        let playing = Activity.shared.source == .local ? LocalPlayer.shared.current?.id : nil
        return list.enumerated().map { i, song in
            let row = CPListItem(text: song.title, detailText: song.artist,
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

    func setupNowPlayingButtons() {
        let shuffle = CPNowPlayingShuffleButton { _ in
            if Activity.shared.source == .local { LocalPlayer.shared.toggleShuffle() } else { YouTubePlayer.shared.toggleShuffle() }
        }
        let repeatButton = CPNowPlayingRepeatButton { _ in
            if Activity.shared.source == .local { LocalPlayer.shared.cycleRepeat() } else { YouTubePlayer.shared.cycleRepeat() }
        }
        CPNowPlayingTemplate.shared.updateNowPlayingButtons([shuffle, repeatButton])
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
