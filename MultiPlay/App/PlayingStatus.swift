import Combine
import Foundation

/// Lo que las pantallas con listas necesitan saber de lo que suena: qué canción, si suena, si el
/// reproductor está listo y los avisos. Sin el tiempo transcurrido.
///
/// Antes esas pantallas observaban el reproductor entero, y cada cambio (el tiempo, una vez por segundo
/// con YouTube y cuatro con tu música; y unos ocho seguidos al tocar una canción) volvía a dibujar las
/// dos pestañas con todas sus listas. Esto solo avisa cuando cambia algo que se ve en ellas.
final class PlayingStatus: ObservableObject {
    @Published private(set) var currentID: String?
    @Published private(set) var isPlaying = false
    @Published private(set) var isReady = false
    @Published private(set) var notice: String?

    static let youtube: PlayingStatus = {
        let status = PlayingStatus()
        let player = YouTubePlayer.shared
        player.$index.combineLatest(player.$queue)
            .map { index, queue in queue.indices.contains(index) ? queue[index].id : nil }
            .removeDuplicates()
            .assign(to: &status.$currentID)
        player.$isPlaying.removeDuplicates().assign(to: &status.$isPlaying)
        player.$isReady.removeDuplicates().assign(to: &status.$isReady)
        player.$notice.removeDuplicates().assign(to: &status.$notice)
        return status
    }()

    static let local: PlayingStatus = {
        let status = PlayingStatus()
        let player = LocalPlayer.shared
        player.$index.combineLatest(player.$queue)
            .map { index, queue in queue.indices.contains(index) ? queue[index].id : nil }
            .removeDuplicates()
            .assign(to: &status.$currentID)
        player.$isPlaying.removeDuplicates().assign(to: &status.$isPlaying)
        return status
    }()
}

/// Guarda en segundo plano: codificar cientos de canciones en el hilo principal frenaba cada toque.
enum Persist {
    private static let queue = DispatchQueue(label: "prisma.persist", qos: .utility)

    static func save<T: Encodable>(_ value: T, forKey key: String, in defaults: UserDefaults) {
        queue.async {
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
        }
    }

    /// Espera a que termine lo pendiente (antes de leer lo guardado).
    static func flush() { queue.sync {} }
}
