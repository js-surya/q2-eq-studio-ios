// SPDX-License-Identifier: GPL-3.0-only
// LRCLIB's lyrics read as the player shows them, and a song's format from the saved library (#20).
import Foundation
import Testing
@testable import Q2_Studio

struct LRCTests {
    @Test func timedLinesInOrder() throws {
        let lyrics = try #require(LRC.parse("[ar:Artist]\n[00:12.30] First\n[01:02.5]Second\n[00:05.00]Intro"))
        #expect(lyrics.synced)
        #expect(lyrics.lines.map(\.ms) == [5000, 12300, 62500])
        #expect(lyrics.lines.map(\.text) == ["Intro", "First", "Second"])
    }

    @Test func aLineWithTwoStampsPlaysTwice() throws {
        let lyrics = try #require(LRC.parse("[00:01.00][00:30.00]Chorus"))
        #expect(lyrics.lines == [.init(ms: 1000, text: "Chorus"), .init(ms: 30000, text: "Chorus")])
    }

    @Test func emptyTimedLinesAreLeftOut() throws {
        let lyrics = try #require(LRC.parse("[00:01.00]One\n[00:02.00]\n[00:03.00]Three"))
        #expect(lyrics.lines.map(\.text) == ["One", "Three"])
    }

    @Test func plainLyricsAreUntimed() throws {
        let lyrics = try #require(LRC.parse("First line\n\nSecond line\n"))
        #expect(!lyrics.synced)
        #expect(lyrics.lines.map(\.text) == ["First line", "Second line"])
    }

    @Test func nothingToShow() {
        #expect(LRC.parse("") == nil)
        #expect(LRC.parse("[ti:Title]\n[ar:Artist]") == nil)
    }
}

struct LibraryFormatTests {
    private func track(_ json: String) throws -> DeckLibrary.Track {
        try JSONDecoder().decode(DeckLibrary.Track.self, from: Data(json.utf8))
    }

    @Test func formatFromDeck() throws {
        let t = try track(#"{"id":"a","t":"Song","a":"Artist","al":0,"n":1,"d":1,"ms":1000,"p":"A/B/01.flac","c":"FLAC","sr":96000,"b":24,"k":4615}"#)
        #expect(t.format?.short == "FLAC · 24-bit · \((96.0).formatted()) kHz")
        #expect(t.format?.kbps == 4615)
    }

    @Test func codecFromTheFileNameWithAnOlderDeck() throws {
        let t = try track(#"{"id":"a","t":"Song","a":"Artist","al":0,"n":1,"d":1,"p":"A/B/01 Song.FLAC"}"#)
        #expect(t.format?.short == "FLAC")
        let unknown = try track(#"{"id":"a","t":"Song","a":"Artist","al":0,"n":1,"d":1,"p":"A/B/01 Song"}"#)
        #expect(unknown.format == nil)
    }
}

struct LyricsStoreTests {
    @Test func noneIsAskedAgainAfterAWeek() {
        let key = LyricsStore.onlineKey(title: "Test \(UUID())", artist: "Nobody", seconds: 1)
        #expect(LyricsStore.online(key) == nil)
        LyricsStore.saveOnline(nil, key: key)
        #expect(LyricsStore.online(key) == .some(nil))
        #expect(LyricsStore.online(key, now: .now + LyricsStore.retryAfter + 60) == nil)
    }
}
