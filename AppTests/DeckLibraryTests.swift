// SPDX-License-Identifier: GPL-3.0-only
// DeckLibrary's own work on the index: the orders, artists and genres it builds, the offline folders,
// and the paths it lets SyncLink play.
import Foundation
import Testing
@testable import Q2_Studio

private struct A: Encodable {
    let id, title, artist: String
    var year: Int? = nil
    var genre: String? = nil
    var art: Bool? = true
}

private struct T: Encodable {
    let id, t, a: String
    let al: Int
    var n = 1, d = 1
    var ms: Int? = 200_000
    var p: String? = nil
}

private func library(_ albums: [A], _ tracks: [T] = []) throws -> DeckLibrary {
    struct Index: Encodable { let albums: [A]; let tracks: [T] }
    return try JSONDecoder().decode(DeckLibrary.self, from: JSONEncoder().encode(Index(albums: albums, tracks: tracks)))
}

@Suite struct DeckLibraryTests {
    fileprivate let albums = [
        A(id: "a0", title: "Zebra", artist: "The Beatles", year: 1969),
        A(id: "a1", title: "Abbey", artist: "Beatles", year: 1965),
        A(id: "a2", title: "middle", artist: "ABBA", year: 1976),
        A(id: "a3", title: "Arrival", artist: "ABBA", year: 1976),
    ]

    @Test func albumOrders() throws {
        let lib = try library(albums)
        // by artist ("The" ignored, any case), then year, then title
        #expect(lib.albumOrder[.artist] == [3, 2, 1, 0])
        // by title, "The" and case ignored
        #expect(lib.albumOrder[.title] == [1, 3, 2, 0])
        // newest first, then artist, then title
        #expect(lib.albumOrder[.year] == [3, 2, 0, 1])
    }

    @Test func songOrders() throws {
        let lib = try library(albums, [
            T(id: "t0", t: "beta", a: "Zed", al: 0),
            T(id: "t1", t: "Alpha", a: "The Abc", al: 1),
            T(id: "t2", t: "alpha", a: "abc", al: 2),
            T(id: "t3", t: "Gamma", a: "Mid", al: 9),  // an album that isn't there
        ])
        #expect(lib.songOrder[.title] == [1, 2, 0, 3])
        #expect(lib.songOrder[.artist] == [1, 2, 3, 0])
        // album titles' order, then a song with no album last
        #expect(lib.songOrder[.album] == [1, 2, 0, 3])
    }

    @Test func recentlyAddedFirstThenTheRestByTitle() throws {
        let lib = try library(albums, [
            T(id: "t0", t: "C", a: "x", al: 0), T(id: "t1", t: "A", a: "x", al: 0), T(id: "t2", t: "B", a: "x", al: 0),
        ])
        #expect(lib.sortedSongs(by: .recentlyAdded, recentIDs: ["t0", "gone"]).map(\.id) == ["t0", "t1", "t2"])
        #expect(lib.sortedSongs(by: .recentlyAdded, recentIDs: ["t2", "t0"], onlyRecent: true).map(\.id) == ["t2", "t0"])
        #expect(lib.sortedSongs(by: .title, recentIDs: ["t0", "t2"], onlyRecent: true).map(\.id) == ["t2", "t0"])
        #expect(lib.sortedSongs(by: .title, recentIDs: ["t0"]).map(\.id) == ["t1", "t2", "t0"])
    }

    @Test func artistsGroupTheirAlbumsNewestFirst() throws {
        let lib = try library([
            A(id: "a0", title: "Old", artist: "Band", year: 1990),
            A(id: "a1", title: "New", artist: "Band", year: 2001),
            A(id: "a2", title: "Solo", artist: "Singer"),
        ])
        #expect(lib.artists.map(\.name) == ["Band", "Singer"])
        #expect(lib.artists[0].albumIndices == [1, 0] && lib.artists[0].albumCount == "2 albums")
        #expect(lib.artists[1].albumCount == "1 album")
        #expect(lib.artistID(forAlbumIndex: 0) == lib.artists[0].id && lib.artistID(forAlbumIndex: 7) == nil)
    }

    @Test func aLongCreditJoinsItsKnownArtist() throws {
        let lib = try library([
            A(id: "a0", title: "One", artist: "Band"),
            A(id: "a1", title: "Two", artist: "Band, Guest, Other"),
            A(id: "a2", title: "Duet", artist: "Simon, Garfunkel"),  // two names stay one artist
        ])
        #expect(Set(lib.artists.map(\.name)) == ["Band", "Simon, Garfunkel"])
        #expect(lib.artists.first { $0.name == "Band" }?.albumIndices.count == 2)
    }

    @Test func theSameAlbumIdIsCountedOnce() throws {
        let lib = try library([A(id: "a0", title: "One", artist: "Band"), A(id: "a0", title: "One", artist: "Band")])
        #expect(lib.artists.map(\.albumIndices) == [[0]])
    }

    @Test func anArtistAlsoAppearsOnOthersAlbums() throws {
        let lib = try library([
            A(id: "a0", title: "Own", artist: "Air", year: 2000),
            A(id: "a1", title: "Soundtrack", artist: "Various Artists", year: 1999),
            A(id: "a2", title: "Guest", artist: "Beck", year: 2005),
            A(id: "a3", title: "Fairground", artist: "Fair Play"),
            A(id: "a4", title: "Rip", artist: ""),
        ], [
            T(id: "t0", t: "One", a: "Air", al: 0),
            T(id: "t1", t: "Two", a: "AIR", al: 1), T(id: "t2", t: "Three", a: "Somebody", al: 1),
            T(id: "t3", t: "Four", a: "Beck feat. Air", al: 2), T(id: "t4", t: "Five", a: "Air; Beck", al: 2),
            T(id: "t5", t: "Six", a: "Fair Play", al: 3),  // a name inside another's
            T(id: "t6", t: "Seven", a: "Air", al: 9),  // on no album
        ])
        func also(_ name: String) throws -> [Int] {
            lib.alsoAppearsOn(try #require(lib.artists.first { $0.name == name }))
        }
        #expect(try also("Air") == [2, 1])  // newest first, each once, not their own
        #expect(try also("Beck") == [])
        #expect(try also("Various Artists") == [] && also("Unknown Artist") == [])
    }

    @Test func theQ2IsAskedForEverySongThatNamesTheArtist() throws {
        let lib = try library([
            A(id: "a0", title: "Uyire", artist: "A. R. Rahman"), A(id: "a1", title: "Moon", artist: "Air"),
            A(id: "a2", title: "Fairground", artist: "Fair Play"), A(id: "a3", title: "Solo", artist: "Adele"),
            A(id: "a4", title: "Film", artist: "Nobody Tagged"),
        ], [
            T(id: "t0", t: "One", a: "A. R. Rahman", al: 0), T(id: "t1", t: "Two", a: "A.R. Rahman, Vairamuthu", al: 0),
            T(id: "t2", t: "Three", a: "Shreya Ghoshal", al: 0),
            T(id: "t3", t: "Four", a: "Air", al: 1), T(id: "t4", t: "Five", a: "Air feat. Beck", al: 1),
            T(id: "t5", t: "Six", a: "Fair Play", al: 2), T(id: "t6", t: "Seven", a: "Adele", al: 3),
            T(id: "t7", t: "Eight", a: "Singer", al: 4),
        ])
        func asked(_ name: String) throws -> String { lib.q2Name(of: try #require(lib.artists.first { $0.name == name })) }
        #expect(try asked("A. R. Rahman") == "%A.%R.%Rahman%")
        #expect(try asked("Air") == "Air")  // %Air% would bring Fair Play's
        #expect(try asked("Adele") == "Adele")  // nothing more to find
        #expect(try asked("Nobody Tagged") == "Nobody Tagged")
    }

    @Test(arguments: [("%A.%R.%Rahman%", "a.r. rahman, Vairamuthu", true), ("Air", "air", true), ("Air", "Fair", false),
                      ("%Air%", "Fair Play", true), ("A%", "BA", false), ("%b", "ab", true), ("%b", "abc", false), ("", "", true)])
    func likeIsSQLites(pattern: String, text: String, matches: Bool) {
        #expect(DeckLibrary.like(pattern, text) == matches)
    }

    @Test func anAlbumListedTwiceIsNotAGuests() throws {
        let lib = try library([
            A(id: "a0", title: "Own", artist: "Band"), A(id: "a0", title: "Own", artist: "Band"),
            A(id: "a1", title: "Hits", artist: "Various Artists"), A(id: "a1", title: "Hits", artist: "Various Artists"),
        ], (0..<4).map { T(id: "t\($0)", t: "Song", a: "Band", al: $0) })
        #expect(lib.alsoAppearsOn(try #require(lib.artists.first { $0.name == "Band" })) == [2])
    }

    @Test func aGuestNamedInJapanese() throws {
        // no spaces between names there, so a name counts wherever it is
        let lib = try library([A(id: "a0", title: "Own", artist: "椎名林檎"), A(id: "a1", title: "Duet", artist: "宇多田ヒカル")],
                              [T(id: "t0", t: "二時間だけのバカンス", a: "宇多田ヒカルと椎名林檎", al: 1)])
        #expect(lib.alsoAppearsOn(try #require(lib.artists.first { $0.name == "椎名林檎" })) == [1])
    }

    @Test func untitledArtistIsUnknown() throws {
        #expect(try library([A(id: "a0", title: "Rip", artist: "")]).artists.map(\.name) == ["Unknown Artist"])
    }

    @Test func artistLookup() throws {
        let lib = try library([A(id: "a0", title: "Out of Time", artist: "R.E.M."), A(id: "a1", title: "X", artist: "Band")])
        let rem = try #require(lib.artists.first { $0.name == "R.E.M." })
        #expect(lib.artist(matching: rem.id)?.name == "R.E.M.")
        #expect(lib.artist(matching: "R. E. M.")?.name == "R.E.M.")
        #expect(lib.artist(matching: "band")?.name == "Band")
        #expect(lib.artist(matching: "Band, Someone Else")?.name == "Band")
        #expect(lib.artist(matching: "Nobody") == nil)
    }

    @Test(arguments: [("R.E.M.", "rem"), ("R. E. M.", "rem"), ("  The  Who ", "the who"), ("AC/DC", "ac/dc")])
    func artistKey(name: String, key: String) {
        #expect(DeckLibrary.artistKey(name) == key)
    }

    @Test func artistDisplayNameDropsRepeats() {
        #expect(DeckLibrary.artistDisplayName("A,  B , a, ") == "A, B")
    }

    @Test(arguments: [("The Who", true, "W"), ("The Who", false, "T"), ("123", true, "#"), ("  élan", true, "É"), ("", true, "#")])
    func letterGroup(title: String, ignoreThe: Bool, letter: String) {
        #expect(DeckLibrary.letterGroup(for: title, ignoreLeadingThe: ignoreThe) == letter)
    }

    @Test func genresAnyCaseWithTheirSongs() throws {
        let lib = try library([
            A(id: "a0", title: "1", artist: "x", genre: "Rock"),
            A(id: "a1", title: "2", artist: "y", genre: " rock "),
            A(id: "a2", title: "3", artist: "z", genre: "Électro"),
            A(id: "a3", title: "4", artist: "w", genre: "  "),
        ], [T(id: "t0", t: "s", a: "x", al: 0), T(id: "t1", t: "s", a: "y", al: 1), T(id: "t2", t: "s", a: "y", al: 1)])
        #expect(lib.genres.count == 2)
        let rock = try #require(lib.genres.first { $0.name.lowercased() == "rock" })
        #expect(rock.albums.count == 2 && rock.songCount == 3)
    }

    @Test func tracksForAnArtistInAlbumOrder() throws {
        let lib = try library([
            A(id: "a0", title: "Old", artist: "Band", year: 1990), A(id: "a1", title: "New", artist: "Band", year: 2001),
        ], [T(id: "old", t: "o", a: "Band", al: 0), T(id: "new", t: "n", a: "Band", al: 1)])
        #expect(lib.tracks(forArtist: lib.artists[0]).map(\.id) == ["new", "old"])
    }

    @Test(arguments: [
        ("Artist/Album/01.flac", "/mnt/mmc/Artist/Album/01.flac"),
        ("/etc/passwd", nil), ("Artist/../../etc", nil), ("", nil),
    ] as [(String, String?)])
    func cardPathStaysOnTheCard(path: String, card: String?) throws {
        #expect(try library([], [T(id: "t", t: "s", a: "x", al: 0, p: path)]).tracks[0].cardPath == card)
    }

    @Test func noArtworkWhenDeckSaysNone() throws {
        let lib = try library([A(id: "a0", title: "1", artist: "x", art: false), A(id: "a1", title: "2", artist: "x", art: nil)])
        #expect(lib.albums.map(\.artworkPath) == [nil, "/api/art/album/a1"])
    }

    @Test func offlineFolders() throws {
        let lib = try library([A(id: "a0", title: "1", artist: "x", art: false), A(id: "a1", title: "2", artist: "x")], [
            T(id: "t0", t: "s", a: "x", al: 0, p: "Band/One/02 b.flac"),
            T(id: "t1", t: "s", a: "x", al: 1, p: "Band/One/01 a.flac"),
            T(id: "t2", t: "s", a: "x", al: 0, p: "loose.mp3"),
            T(id: "t3", t: "s", a: "x", al: 0, p: "abba/x.mp3"),
            T(id: "t4", t: "s", a: "x", al: 0, p: nil),
        ])
        let root = lib.offlineFolder(at: "/")
        #expect(root.dirs?.map(\.path) == ["abba", "Band"] && root.tracks == ["t2"])
        #expect(root.dirs?.last?.art == "/api/art/album/a1")  // the first song with art gives the folder's
        let one = lib.offlineFolder(at: "/Band/One/")
        #expect(one.dirs?.isEmpty == true && one.tracks == ["t1", "t0"])
        #expect(lib.offlineFolder(at: "Band").dirs?.map(\.name) == ["One"])
        #expect(lib.offlineFolder(at: "Nowhere").tracks?.isEmpty == true)
    }

    @Test func durationSummary() throws {
        let lib = try library([], [T(id: "a", t: "s", a: "x", al: 0, ms: 120_000), T(id: "b", t: "s", a: "x", al: 0, ms: 61_000)])
        let summary = DeckLibrary.durationSummary(for: lib.tracks)
        #expect(summary.hasPrefix("2 songs · ") && summary != "2 songs · ")
        let quiet = try library([], [T(id: "a", t: "s", a: "x", al: 0, ms: nil)])
        #expect(DeckLibrary.durationSummary(for: quiet.tracks) == "1 song")
        #expect(DeckLibrary.durationSummary(for: []) == "0 songs")
    }
}
