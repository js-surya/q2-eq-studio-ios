// SPDX-License-Identifier: GPL-3.0-only
// DeckClient against StubDeck: what it sends (paths, sign-in, the X-Q2 header, JSON bodies) and how it
// reads what comes back (errors, the live state's events, artwork routes it refuses).
import Foundation
import Testing
@testable import Q2_Studio

@Suite(.serialized) struct DeckClientTests {
    // Signing in

    @Test func pinSignInKeepsDecksCookie() async throws {
        let deck = try await StubDeck()
        deck.on("POST", "/api/login", .json(#"{"ok":true}"#, headers: ["Set-Cookie": "q2deck=SECRET; Path=/; HttpOnly; SameSite=Strict"]))
        let link = try await DeckClient.signIn(base: deck.base, pin: "123456")
        #expect(link.key == "SECRET" && link.base == deck.base)
        let sent = try #require(deck.requests.first)
        #expect(sent.header("X-Q2") == "1" && sent.header("Content-Type") == "application/json")
        #expect(sent.json?["pin"] as? String == "123456")
    }

    @Test func oneSignInForDeckOrEQStudio() async throws {
        let deck = try await StubDeck()
        deck.on("POST", "/api/login", .json("{}", headers: ["Set-Cookie": "q2eq=EQKEY; Path=/"]))
        guard case let .eq(link) = try await DeckClient.signInUnified(base: deck.base, pin: "1") else {
            Issue.record("EQ Studio's cookie read as Deck's")
            return
        }
        #expect(link.key == "EQKEY")
        deck.on("POST", "/api/login", .json("{}", headers: ["Set-Cookie": "q2deck=DECKKEY; Path=/"]))
        guard case let .deck(other) = try await DeckClient.signInUnified(base: deck.base, pin: "1") else {
            Issue.record("Deck's cookie not read")
            return
        }
        #expect(other.key == "DECKKEY")
    }

    @Test func aSignInWithNoCookieIsInvalid() async throws {
        let deck = try await StubDeck()
        deck.on("POST", "/api/login", .json("{}"))
        #expect(await deckError { _ = try await DeckClient.signIn(base: deck.base, pin: "1") } == "invalid")
        #expect(await deckError { _ = try await DeckClient.signInUnified(base: deck.base, pin: "1") } == "invalid")
    }

    @Test(arguments: [(401, "Wrong PIN"), (429, "Too many tries: wait a minute")])
    func aRefusedPinSaysWhy(status: Int, message: String) async throws {
        // a wrong PIN is Deck's sentence, never "sign in again"
        let deck = try await StubDeck()
        deck.on("POST", "/api/login", .json(#"{"error":"\#(message)"}"#, status: status))
        #expect(await deckError { _ = try await DeckClient.signIn(base: deck.base, pin: "0") } == "refused: \(message)")
    }

    // Every request

    @Test func requestsCarryTheKeyAndTheHeader() async throws {
        let deck = try await StubDeck()
        deck.on("GET", "/api/info", .json(Fixture.info))
        let info = try await deck.client.info()
        #expect(info.name == "Deck")
        let sent = try #require(deck.requests.first)
        #expect(sent.method == "GET" && sent.path == "/api/info")
        #expect(sent.header("Cookie") == "q2deck=KEY123" && sent.header("X-Q2") == "1")
    }

    @Test(arguments: [
        (StubDeck.Reply.json(#"{"error":"sign in"}"#, status: 401), "signIn"),
        (StubDeck.Reply.json(#"{"error":"no"}"#, status: 404), "missing"),
        (StubDeck.Reply.json(#"{"error":"The card is away"}"#, status: 503), "refused: The card is away"),
        (StubDeck.Reply(status: 500, headers: [:], body: Data("oops".utf8)), "refused: Deck answered with HTTP 500."),
        (StubDeck.Reply.json("not json"), "other"),
    ])
    func errors(reply: StubDeck.Reply, error: String) async throws {
        let deck = try await StubDeck()
        deck.on("GET", "/api/queue", reply)
        let got = await deckError { _ = try await deck.client.queue() }
        #expect(got?.hasPrefix(error) == true, "\(got ?? "nil")")
    }

    @Test func verifyWantsDeck() async throws {
        let deck = try await StubDeck()
        deck.on("GET", "/api/info", .json(#"{"name":"EQ Studio"}"#))
        #expect(await deckError { try await deck.client.verify() } == "invalid")
        #expect(await deckError { try await deck.client.probe() } == "invalid")
    }

    // Commands

    @Test func aCommandIsPostedAsJSON() async throws {
        let deck = try await StubDeck()
        deck.on("POST", "/api/cmd", .json(#"{"ok": true, "v": 43}"#))
        try await deck.client.command(DeckCommand(op: "seek", ms: 90000))
        let sent = try #require(deck.requests.first)
        #expect(sent.method == "POST" && sent.header("X-Q2") == "1")
        #expect(sent.json?["op"] as? String == "seek" && sent.json?["ms"] as? Int == 90000)
    }

    @Test(arguments: [(#"{"ok": false, "error": "No output connected"}"#, "refused: No output connected"),
                      (#"{"ok": false}"#, "refused: The Q2 couldn't do that.")])
    func aCommandTheQ2Refuses(reply: String, error: String) async throws {
        let deck = try await StubDeck()
        deck.on("POST", "/api/cmd", .json(reply))
        #expect(await deckError { try await deck.client.command(DeckCommand(op: "play")) } == error)
    }

    // What's installed beside Deck

    @Test func mixtapeIsAskedWithHEAD() async throws {
        let deck = try await StubDeck()
        #expect(try await deck.client.hasMixtape() == false)
        deck.on("HEAD", "/api/mixes", .json(Fixture.mixes))
        #expect(try await deck.client.hasMixtape() == true)
        #expect(deck.requests.map(\.method) == ["HEAD", "HEAD"])  // HEAD runs nothing on the Q2
    }

    @Test func eqStudio() async throws {
        let deck = try await StubDeck()
        #expect(try await deck.client.hasEQStudio() == false)  // an older Deck: no /api/eq
        deck.on("GET", "/api/eq", .json(#"{"installed": false}"#))
        #expect(try await deck.client.hasEQStudio() == false)
        deck.on("GET", "/api/eq", .json(#"{"installed": true}"#))
        #expect(try await deck.client.hasEQStudio() == true)
    }

    // The library, folders, playlists, lyrics

    @Test func libraryKeepsTheBytesForTheCache() async throws {
        let deck = try await StubDeck()
        deck.on("GET", "/api/library", .json(Fixture.library, headers: ["ETag": "\"a1b2\""]))
        let download = try #require(try await deck.client.downloadLibrary())
        #expect(download.library.tracks.count == 1 && download.data == Data(Fixture.library.utf8))
        #expect(download.etag == "\"a1b2\"")
        #expect(deck.requests.first?.header("If-None-Match") == nil)
    }

    @Test func anUnchangedLibraryIsntSentAgain() async throws {
        // the saved library's ETag: Deck answers 304 with nothing, and the app keeps what it has
        let deck = try await StubDeck()
        deck.on("GET", "/api/library", StubDeck.Reply(status: 304, headers: ["ETag": "\"a1b2\""]))
        #expect(try await deck.client.downloadLibrary(ifNoneMatch: "\"a1b2\"") == nil)
        #expect(deck.requests.first?.header("If-None-Match") == "\"a1b2\"")
    }

    @Test func rescan() async throws {
        let deck = try await StubDeck()
        deck.on("POST", "/api/library/rescan", .json(#"{"ok": true}"#))
        try await deck.client.rescanLibrary()
        deck.on("POST", "/api/library/rescan", .json(#"{"ok": false}"#))
        #expect(await deckError { try await deck.client.rescanLibrary() } == "refused: Deck couldn't rescan the card.")
    }

    @Test func aFolderPathIsAQuery() async throws {
        let deck = try await StubDeck()
        deck.on("GET", "/api/folders", .json(Fixture.folders))
        _ = try await deck.client.folder("Band & Friends/Live #2")
        let sent = try #require(deck.requests.first)
        #expect(sent.query.first { $0.name == "path" }?.value == "Band & Friends/Live #2")
    }

    @Test func aPlaylistsTracks() async throws {
        let deck = try await StubDeck()
        deck.on("GET", "/api/playlists/ab12", .json(#"{"id": "ab12", "name": "Road", "tracks": ["t1", "t2"]}"#))
        #expect(try await deck.client.playlist("ab12") == ["t1", "t2"])
        deck.on("GET", "/api/playlists/ab12", .json(#"{"id": "ab12", "name": "Road"}"#))
        #expect(try await deck.client.playlist("ab12") == [])
    }

    @Test func lyrics() async throws {
        let deck = try await StubDeck()
        deck.on("GET", "/api/lyrics/9f3c1a0b2d4e", .json(#"{"synced": true, "lines": [{"ms": 12300, "text": "First line"}]}"#))
        let lyrics = try await deck.client.lyrics(for: "9f3c1a0b2d4e")
        #expect(lyrics.synced && lyrics.lines.first?.ms == 12300)
        // a song outside the library is a 404, which the session shows as no lyrics
        #expect(await deckError { _ = try await deck.client.lyrics(for: "other") } == "missing")
    }

    // Mixes

    @Test func aMixAndItsReroll() async throws {
        let deck = try await StubDeck()
        deck.on("POST", "/api/mix", .json(Fixture.mix))
        let mix = try await deck.client.mix("deep")
        _ = try await deck.client.mix("deep", operation: "reroll", ids: mix.songs.map(\.id))
        _ = try await deck.client.mix("song", track: "9f3c1a0b2d4e")
        let bodies = deck.requests.map(\.json)
        #expect(bodies[0]?["key"] as? String == "deep" && bodies[0]?["op"] == nil)
        #expect(bodies[1]?["op"] as? String == "reroll" && bodies[1]?["ids"] as? [Int] == [4123, 4124])
        #expect(bodies[2]?["key"] as? String == "song" && bodies[2]?["track"] as? String == "9f3c1a0b2d4e")
    }

    @Test func savingAMix() async throws {
        let deck = try await StubDeck()
        let said = "“Deep Cuts Mixtape 2026-11-29” joins Playlists once nothing plays and you've left the Library"
        deck.on("POST", "/api/mix", .json(#"{"saved": true, "said": "\#(said)"}"#))
        let mix = try JSONDecoder().decode(DeckMix.self, from: Data(Fixture.mix.utf8))
        #expect(try await deck.client.save(mix) == said)
        let sent = try #require(deck.requests.first?.json)
        #expect(sent["op"] as? String == "save" && sent["key"] as? String == "deep" && sent["ids"] as? [Int] == [4123, 4124])
        deck.on("POST", "/api/mix", .json(#"{"saved": false, "said": "Nothing to save"}"#))
        #expect(await deckError { _ = try await deck.client.save(mix) } == "refused: Nothing to save")
    }

    // Artwork: only Deck's own picture routes, with the size the app asks for

    @Test(arguments: [
        ("/api/art/album/77aa01bc", "/api/art/album/77aa01bc", ["s": "192"]),
        ("/api/art/album/77aa01bc?s=768", "/api/art/album/77aa01bc", ["s": "192"]),
        ("/api/art/folder?path=Artist%2FAlbum", "/api/art/folder", ["path": "Artist/Album", "s": "192"]),
        ("/api/art/folder?path=My+Band", "/api/art/folder", ["path": "My Band", "s": "192"]),
    ])
    func artwork(path: String, sentPath: String, query: [String: String]) async throws {
        let deck = try await StubDeck()
        deck.on("GET", sentPath, StubDeck.Reply(status: 200, headers: ["Content-Type": "image/jpeg"], body: Data([0xFF, 0xD8])))
        #expect(try await deck.client.artwork(path, size: 192) == Data([0xFF, 0xD8]))
        let sent = try #require(deck.requests.first)
        #expect(Dictionary(sent.query.map { ($0.name, $0.value ?? "") }) { $1 } == query)
    }

    @Test(arguments: ["http://evil.example/api/art/album/1", "//evil.example/api/art/album/1", "/api/cmd",
                      "/api/art/../library", "api/art/album/1", "file:///api/art/album/1"])
    func artworkNeverLeavesDecksPictures(path: String) async throws {
        let deck = try await StubDeck()
        #expect(await deckError { _ = try await deck.client.artwork(path) } == "invalid")
        #expect(deck.requests.isEmpty)
    }

    // The live state: Server-Sent Events

    static let events = """
    : keep-alive\r
    event: library\r
    data: {"state":"scanning","scanned":800,"total":1987}\r
    \r
    event: state\r
    id: 41\r
    data: \(Fixture.state.replacingOccurrences(of: "\n", with: ""))\r
    \r
    event: patch\r
    id: 42\r
    data: {"v":42,\r
    data: "playback":{"status":"paused","posMs":61200,"lenMs":241000}}\r
    \r
    event: patch\r
    data: {"v":43, "accent": null}\r
    \r

    """

    @MainActor @Test func theLiveStateThenItsPatches() async throws {
        let deck = try await StubDeck()
        deck.on("GET", "/api/events", .events(Self.events))
        var seen: [(full: Bool, state: DeckState)] = []
        let error = await deckError { try await deck.client.monitor { seen.append(($1, $0)) } }
        #expect(error == "refused: Deck disconnected.")  // the stream ending is a disconnection
        #expect(seen.map(\.full) == [true, false, false])  // the library event isn't a state
        #expect(seen[0].state.track?.id == "9f3c1a0b2d4e")
        #expect(seen[1].state.playback?.status == "paused" && !seen[1].state.includesTrack)  // two data lines, one JSON
        #expect(seen[2].state.includesAccent && seen[2].state.accent == nil)
    }

    @MainActor @Test func aSnapshotIsTheFirstFullState() async throws {
        let deck = try await StubDeck()
        deck.on("GET", "/api/events", .events(Self.events))
        let state = try await deck.client.playbackSnapshot()
        #expect(state.playback?.status == "playing" && state.volume?.level == 42)
    }

    @MainActor @Test func aStreamWithNoStateHasNoSnapshot() async throws {
        let deck = try await StubDeck()
        deck.on("GET", "/api/events", .events("event: patch\ndata: {\"v\":1}\n\n"))
        #expect(await deckError { _ = try await deck.client.playbackSnapshot() } == "refused: Deck disconnected.")
    }

    @MainActor @Test func aLineThatNeverEndsIsRefused() async throws {
        let deck = try await StubDeck()
        deck.on("GET", "/api/events", .events("data: " + String(repeating: "x", count: 300 * 1024)))
        #expect(await deckError { try await deck.client.monitor { _, _ in } } == "invalid")
    }

    @MainActor @Test func anEventOfTooManyLinesIsRefused() async throws {
        let deck = try await StubDeck()
        deck.on("GET", "/api/events", .events("event: state\n" + String(repeating: "data: x\n", count: 40) + "\n"))
        #expect(await deckError { try await deck.client.monitor { _, _ in } } == "invalid")
    }
}

@Suite struct DeckAddressTests {
    @Test(arguments: [
        ("192.168.1.20", "http://192.168.1.20:8030"),
        (" 192.168.1.20:8031 ", "http://192.168.1.20:8031"),
        ("q2deck.local:8030/whatever?k=abc", "http://q2deck.local:8030"),
        ("https://q2-pod.tail1234.ts.net:8030", "https://q2-pod.tail1234.ts.net:8030"),
    ])
    func typedAddresses(text: String, base: String) {
        #expect(DeckClient.address(text)?.absoluteString == base)
    }

    @Test(arguments: ["", "   ", "ftp://q2:21", "http://user:pw@q2:8030", "http://"])
    func notAnAddress(text: String) {
        #expect(DeckClient.address(text) == nil)
    }

    @Test func theQRCodesAddress() throws {
        let link = try #require(Q2Link(scanned: "http://q2deck.local:8030/?k=abc123"))
        #expect(link.base.absoluteString == "http://q2deck.local:8030" && link.key == "abc123" && link.address == "q2deck.local:8030")
        #expect(Q2Link(scanned: "http://q2deck.local:8030/") == nil)
        #expect(Q2Link(scanned: "javascript://x/?k=1") == nil)
    }
}

@Suite struct WorkspaceTests {
    @Test(arguments: [(nil, StudioWorkspace.eq), ("eq", .eq), ("deck", .deck), ("mixtape", .deck), ("junk", .eq)] as [(String?, StudioWorkspace)])
    func startup(saved: String?, workspace: StudioWorkspace) {
        #expect(StudioWorkspace.startup(from: saved) == workspace)
    }
}

@Suite struct LockScreenVolumeTests {
    @Test(arguments: [(100, 5), (30, 2), (15, 1), (1, 1), (0, 1)])
    func aPressIsFivePercentOfTheRange(max: Int, step: Int) {
        #expect(DeckLiveActivity.volumeStep(max: max, up: true) == step)
        #expect(DeckLiveActivity.volumeStep(max: max, up: false) == -step)
    }
}
