// SPDX-License-Identifier: GPL-3.0-only
// Deck's answers as its docs/api.md (q2-deck 1.5.1) shows them, decoded by the app's models: a change
// in Deck's JSON that the app can't read fails here, not on a phone.
import Foundation
import Testing
@testable import Q2_Studio

enum Fixture {
    static let info = """
    {"name": "Deck", "version": "1.5.1", "player": true, "screen": true,
     "library": {"state": "ready", "tracks": 1987, "albums": 160, "artists": 90, "scanned": 1987, "total": 1987, "etag": "\\"a1b2\\""}}
    """

    static let state = """
    {
      "v": 42,
      "connected": true,
      "playback": {"status": "playing", "posMs": 61200, "lenMs": 241000, "owner": "player"},
      "track": {
        "id": "9f3c1a0b2d4e", "path": "Artist/Album/03 Song.flac",
        "title": "Song", "artist": "Artist", "album": "Album", "albumArtist": "Artist",
        "genre": "Rock", "track": 3, "disc": 1, "year": 2001,
        "albumId": "77aa01bc", "artistId": "1b2c3d4e",
        "art": "/api/art/album/77aa01bc",
        "format": {"codec": "FLAC", "sampleRate": 44100, "bits": 16, "channels": 2, "kbps": 912}
      },
      "volume": {"level": 42, "max": 100},
      "output": "jack",
      "modes": {"shuffle": 0, "repeat": 2, "group": 0},
      "heart": false,
      "accent": "#447cdd",
      "queue": {"hash": "c0ffee12", "pos": 2, "count": 14, "upNext": [3, 4, 5]}
    }
    """

    static let queue = """
    {"hash": "c0ffee12", "pos": 2, "count": 14, "items": [
      {"i": 0, "id": "9f3c1a0b2d4e", "title": "Song", "artist": "Artist", "album": "Album", "ms": 241000, "art": "/api/art/album/77aa01bc"},
      {"i": 1, "id": null, "title": "Stray", "artist": "Someone", "album": "", "ms": 0, "art": null}
    ]}
    """

    static let library = """
    {
      "etag": "\\"a1b2\\"",
      "artists": [{"id": "1b2c3d4e", "name": "Artist"}],
      "albums": [{"id": "77aa01bc", "title": "Album", "artist": "Artist", "artistId": "1b2c3d4e", "year": 2001, "genre": "Rock", "art": true}],
      "tracks": [{"id": "9f3c1a0b2d4e", "t": "Song", "a": "Artist", "al": 0, "n": 3, "d": 1, "ms": 241000, "y": 2001, "g": "Rock", "p": "Artist/Album/03 Song.flac"}]
    }
    """

    static let folders = """
    {"path": "Artist", "dirs": [{"name": "Album", "path": "Artist/Album", "art": "/api/art/folder?path=Artist%2FAlbum"}], "tracks": ["9f3c1a0b2d4e"]}
    """

    static let mixes = """
    {"today": {"name": "Your mix for Sunday", "sub": "Like Band", "key": "artist 1a2b3c4d"},
     "recent": [{"name": "Deep Cuts", "sub": "12 songs · 2026-11-29", "key": "recent 0"}],
     "lastfm": true, "listenbrainz": false, "heard": 1830, "songs": 1987}
    """

    static let mix = """
    {"key": "deep", "name": "Deep Cuts", "said": "", "songs": [
      {"id": 4123, "path": "/mnt/mmc/Band/Album/03 Song.flac", "title": "Song", "artist": "Band", "sec": 241, "track": "9f3c1a0b2d4e"},
      {"id": 4124, "path": "/mnt/mmc/Band/Album/04 Other.flac", "title": "Other", "artist": "Band", "sec": 200, "track": null}
    ]}
    """
}

private func decode<T: Decodable>(_ type: T.Type, _ text: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(text.utf8))
}

@Suite struct DeckDecodingTests {
    @Test func info() throws {
        let info = try decode(DeckInfo.self, Fixture.info)
        #expect(info.name == "Deck" && info.screen == true)
        #expect(info.library == DeckLibraryStatus(state: "ready", scanned: 1987, total: 1987, etag: "\"a1b2\""))
    }

    @Test func aFullStateReadsEverything() throws {
        let state = try decode(DeckState.self, Fixture.state)
        #expect(state.connected == true && state.output == "jack" && state.heart == false && state.accent == "#447cdd")
        #expect(state.playback?.status == "playing" && state.playback?.posMs == 61200 && state.playback?.lenMs == 241000)
        let track = try #require(state.track)
        #expect(track.id == "9f3c1a0b2d4e" && track.title == "Song" && track.albumId == "77aa01bc")
        #expect(track.art == "/api/art/album/77aa01bc")
        #expect(state.volume?.level == 42 && state.volume?.max == 100)
        #expect(state.modes?.shuffle == 0 && state.modes?.repeatMode == 2)
        #expect(state.queue == DeckQueueState(hash: "c0ffee12", pos: 2, upNext: [3, 4, 5]))
        #expect(state.includesTrack && state.includesVolume && state.includesAccent)
    }

    @Test func aPatchSaysWhichKeysItCarries() throws {
        let patch = try decode(DeckState.self, #"{"v":43, "playback":{"status":"paused","posMs":61200,"lenMs":241000}}"#)
        #expect(patch.playback?.status == "paused")
        #expect(!patch.includesTrack && !patch.includesVolume && !patch.includesAccent)
        #expect(patch.track == nil && patch.connected == nil && patch.queue == nil)
    }

    @Test func aNullTrackOrAccentIsStillCarried() throws {
        // nothing loaded, and a Q2 Pod that gives no accent: both mean "clear it", not "unchanged"
        let patch = try decode(DeckState.self, #"{"v":44, "track": null, "accent": null, "volume": null}"#)
        #expect(patch.includesTrack && patch.track == nil)
        #expect(patch.includesAccent && patch.accent == nil)
        #expect(patch.includesVolume && patch.volume == nil)
    }

    @Test func formatDescription() throws {
        let track = try #require(try decode(DeckState.self, Fixture.state).track)
        #expect(track.format?.description == "FLAC · 16-bit · \((44.1).formatted()) kHz · 912 kbps")
        let mp3 = try decode(DeckAudioFormat.self, #"{"codec": "mp3", "sampleRate": 0, "bits": 0, "kbps": 320}"#)
        #expect(mp3.description == "MP3 · 320 kbps")
        #expect(try decode(DeckAudioFormat.self, "{}").description == "")
    }

    @Test func queueWithASongOutsideTheLibrary() throws {
        let queue = try decode(DeckQueue.self, Fixture.queue)
        #expect(queue.pos == 2 && queue.hash == "c0ffee12" && queue.items.count == 2)
        #expect(queue.items[0].trackID == "9f3c1a0b2d4e" && queue.items[0].ms == 241000 && queue.items[0].id == 0)
        #expect(queue.items[1].trackID == nil && queue.items[1].art == nil && queue.items[1].ms == 0)
    }

    @Test(arguments: [
        (#"{"synced": true, "lines": [{"ms": 12300, "text": "First line"}]}"#, true, 1),
        (#"{"synced": false, "lines": [{"ms": 0, "text": "Plain"}, {"ms": 0, "text": "Words"}]}"#, false, 2),
        (#"{"synced": false, "lines": []}"#, false, 0),
    ])
    func lyrics(text: String, synced: Bool, count: Int) throws {
        let lyrics = try decode(DeckLyrics.self, text)
        #expect(lyrics.synced == synced && lyrics.lines.count == count)
    }

    @Test func theLibraryIgnoresWhatItDoesntUse() throws {
        let library = try decode(DeckLibrary.self, Fixture.library)
        #expect(library.albums.map(\.id) == ["77aa01bc"] && library.tracks.map(\.id) == ["9f3c1a0b2d4e"])
        #expect(library.albums[0].artworkPath == "/api/art/album/77aa01bc")
        #expect(library.tracks[0].cardPath == "/mnt/mmc/Artist/Album/03 Song.flac")
        #expect(library.artists.map(\.name) == ["Artist"] && library.genres.map(\.name) == ["Rock"])
    }

    @Test func folders() throws {
        let folder = try decode(DeckFolder.self, Fixture.folders)
        #expect(folder.dirs?.map(\.path) == ["Artist/Album"] && folder.tracks == ["9f3c1a0b2d4e"])
        #expect(folder.dirs?.first?.art == "/api/art/folder?path=Artist%2FAlbum")
    }

    @Test func playlists() throws {
        let list = try decode(DeckPlaylists.self, #"{"playlists": [{"id": "ab12", "name": "Road", "count": 31}]}"#)
        #expect(list.playlists?.map(\.name) == ["Road"] && list.playlists?.first?.count == 31)
    }

    @Test func mixesMenu() throws {
        let menu = try decode(DeckMixMenu.self, Fixture.mixes)
        #expect(menu.today?.key == "artist 1a2b3c4d" && menu.recent?.map(\.key) == ["recent 0"])
        #expect(menu.listenbrainz == false)
        let empty = try decode(DeckMixMenu.self, #"{"today": null, "recent": [], "lastfm": true, "listenbrainz": true}"#)
        #expect(empty.today == nil && empty.recent?.isEmpty == true)
    }

    @Test func aMixWithASongDeckHasntRead() throws {
        let mix = try decode(DeckMix.self, Fixture.mix)
        #expect(mix.key == "deep" && mix.name == "Deep Cuts" && mix.said == "")
        #expect(mix.songs.map(\.id) == [4123, 4124] && mix.songs.map(\.track) == ["9f3c1a0b2d4e", nil])
    }

    @Test func commandsSendOnlyTheirFields() throws {
        func sent(_ command: DeckCommand) throws -> [String: AnyHashable] {
            try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(command)) as? [String: AnyHashable])
        }
        #expect(try sent(DeckCommand(op: "toggle")) == ["op": "toggle"])
        #expect(try sent(DeckCommand(op: "seek", ms: 90000)) == ["op": "seek", "ms": 90000])
        #expect(try sent(DeckCommand(op: "insert", tracks: ["a", "b"], destination: "next"))
                == ["op": "insert", "tracks": ["a", "b"] as [String], "where": "next"])
        #expect(try sent(DeckCommand(op: "heart", on: true)) == ["op": "heart", "on": true])
        #expect(try sent(DeckCommand(op: "touch", phase: "d", x: 374, y: 0)) == ["op": "touch", "phase": "d", "x": 374, "y": 0])
    }
}
