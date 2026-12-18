import XCTest
@testable import MultiPlay

/// Álbumes para el Cover Flow y la vista de casete.
final class AlbumTests: XCTestCase {
    private func song(_ title: String, _ artist: String, album: String = "", track: Int = 0,
                      albumArtist: String = "") -> Song {
        Song(source: .file("\(artist)/\(title).mp3"), title: title, artist: artist, duration: 180, url: nil,
             album: album, track: track, albumArtist: albumArtist)
    }

    func testLocalSongsAreGroupedIntoAlbums() throws {
        let songs = [
            song("Tercera", "Soda Stereo", album: "Canción Animal", track: 3),
            song("Primera", "Soda Stereo", album: "Canción Animal", track: 1),
            song("Suelta", "Soda Stereo"),
            song("Otra", "Café Tacvba", album: "Re", track: 2),
            song("Sin número", "Soda Stereo", album: "canción animal"),
            song("Mix 1", "Varios A", album: "Recopilatorio", albumArtist: "Varios"),
            song("Mix 2", "Varios B", album: "Recopilatorio", albumArtist: "Varios")
        ]
        let albums = AlbumIndex.local(songs)
        XCTAssertEqual(albums.map(\.title), ["Re", "Canción Animal", AlbumIndex.singlesTitle, "Recopilatorio"],
                       "Ordenados por artista; los sencillos al final de cada artista")
        let animal = try XCTUnwrap(albums.first { $0.title == "Canción Animal" })
        XCTAssertEqual(animal.local.map(\.title), ["Primera", "Tercera", "Sin número"],
                       "Por número de pista (sin mayúsculas ni tildes que separen el álbum)")
        XCTAssertEqual(animal.artist, "Soda Stereo")
        XCTAssertEqual(albums.first { $0.title == "Recopilatorio" }?.count, 2, "Recopilatorio con varios artistas = un álbum")
        XCTAssertEqual(animal.duration, 540)
        if case .song(let cover) = animal.cover { XCTAssertEqual(cover?.title, "Primera") } else { XCTFail("Carátula") }
    }

    func testYouTubeAlbumsComeFromYourSongs() {
        func yt(_ id: String, _ album: String, _ artist: String = "Shakira") -> YouTubeSong {
            YouTubeSong(id: id, title: "T\(id)", artist: artist, album: album, duration: 200,
                        thumbnail: "https://example.com/\(id).jpg")
        }
        let albums = AlbumIndex.youtube([yt("1", "Pies Descalzos"), yt("2", ""), yt("3", "Pies Descalzos"),
                                          yt("1", "Pies Descalzos"), yt("4", "Fijación Oral"), yt("5", "Vida", "Fonseca")])
        XCTAssertEqual(albums.map(\.title), ["Vida", "Fijación Oral", "Pies Descalzos"])
        XCTAssertEqual(albums.last?.online.map(\.id), ["1", "3"], "Sin repetidas ni canciones sin álbum")
        XCTAssertEqual(albums.last?.cover, .url(URL(string: "https://example.com/1.jpg")))
    }

    func testLettersForFastScrolling() {
        let albums = AlbumIndex.local([song("a", "ABBA", album: "Gold"), song("b", "Aventura", album: "K.O.B."),
                                       song("c", "Bunbury", album: "Flamingos"), song("d", "50 Cent", album: "Massacre")])
        XCTAssertEqual(AlbumIndex.letters(albums).map { $0.letter }, ["#", "A", "B"])
        XCTAssertEqual(AlbumIndex.letters(albums).map { $0.index }, [0, 1, 3])
    }

    func testPlayerLookIsRemembered() throws {
        let suite = "AlbumTests.settings"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.playerStyle, .modern, "Por defecto, la vista moderna")
        settings.playerStyle = .cassette
        settings.cassetteFinish = .red
        let reopened = AppSettings(defaults: defaults)
        XCTAssertEqual(reopened.playerStyle, .cassette)
        XCTAssertEqual(reopened.cassetteFinish, .red)
    }

    func testCarPlayListsAlbums() {
        let albums = AlbumIndex.local([song("a", "ABBA", album: "Gold"), song("b", "Bunbury", album: "Flamingos")])
        let rows = CarPlaySceneDelegate().albumRows(albums)
        XCTAssertEqual(rows.map(\.text), ["Gold", "Flamingos"])
        XCTAssertEqual(rows.first?.detailText, "ABBA · 1 canción")
    }
}
