// SPDX-License-Identifier: GPL-3.0-only
// What a play request carries (#22). The Q2 puts a message back together from its writes with no check on
// its length: when a piece goes missing, the next message is read as the rest of this one, and the Q2
// restarts. A request split over two writes can lose one, so these fit a single write, long Japanese
// names included, and leave out the song's path, which the Q2 reads for a folder's songs alone.
import Foundation
import Testing
@testable import Q2_Studio

private let path = "/mnt/mmc/Music/宇多田ヒカル/ファントーム (デラックス・エディション)/08 - 愛されたいって願ってるだけなのに.flac"

private func fitsOneWrite(_ payload: [UInt8]) -> Bool {
    let frame = SyncLinkMessage.frame(sequence: 100, command: 0x18, kind: 3, payload: payload)
    return SyncLinkMessage.writes(frame, limit: 180).count == 1
}

@Suite struct SyncLinkPlayTests {
    @Test func anAlbumsSongIsItsAlbumAndPlace() {
        let request = SyncLinkAlbum.play("ファントーム (デラックス・エディション)", index: 7)
        #expect(SyncLinkMessage.integer(1, in: request) == 8)
        let keyword = SyncLinkMessage.bytes(2, in: request) ?? []
        #expect(SyncLinkMessage.text(8, in: keyword) == "ファントーム (デラックス・エディション)")
        #expect(SyncLinkMessage.bytes(3, in: request) == nil)
        #expect(SyncLinkMessage.integer(4, in: request) == 7)
        #expect(fitsOneWrite(request))
    }

    @Test func aFoundSongIsItsSearchAndPlace() {
        let request = SyncLinkSearch.play("愛されたいって願ってるだけなのに", index: 3)
        #expect(SyncLinkMessage.integer(1, in: request) == 18)
        #expect(SyncLinkMessage.bytes(3, in: request) == nil)
        #expect(SyncLinkMessage.integer(4, in: request) == 3)
        #expect(SyncLinkMessage.text(8, in: request) == "愛されたいって願ってるだけなのに")
        #expect(fitsOneWrite(request))
    }

    @Test func anArtistAndAPlaylistGoWithoutAPath() {
        let artist = SyncLinkArtist.play("宇多田ヒカル")
        #expect(SyncLinkMessage.integer(1, in: artist) == 9)
        #expect(SyncLinkMessage.text(2, in: SyncLinkMessage.bytes(2, in: artist) ?? []) == "宇多田ヒカル")
        #expect(SyncLinkMessage.bytes(3, in: artist) == nil)

        let playlist = SyncLinkPlaylist.play(index: 2, id: 1)
        #expect(SyncLinkMessage.integer(1, in: playlist) == 15)
        #expect(SyncLinkMessage.bytes(3, in: playlist) == nil)
        #expect(SyncLinkMessage.integer(4, in: playlist) == 2)
        #expect(SyncLinkMessage.integer(5, in: playlist) == 1)
    }

    @Test func anAlbumsSongIsFoundInTheQ2sListOfThatAlbum() {
        func list(_ paths: [String], total: Int) -> [UInt8] {
            SyncLinkMessage.number(1, UInt64(total)) + paths.flatMap { SyncLinkMessage.blob(2, SyncLinkMessage.string(3, $0)) }
        }
        let ours: Set = ["/mnt/mmc/a.flac", "/mnt/mmc/b.flac"]
        #expect(SyncLinkAlbum.place(of: "/mnt/mmc/b.flac", in: list(["/mnt/mmc/a.flac", "/mnt/mmc/b.flac"], total: 2), album: ours) == 1)
        // the Q2 files another album's song under the same name: its queue would hold both
        #expect(SyncLinkAlbum.place(of: "/mnt/mmc/b.flac", in: list(["/mnt/mmc/b.flac", "/mnt/mmc/c.flac"], total: 2), album: ours) == nil)
        #expect(SyncLinkAlbum.place(of: "/mnt/mmc/b.flac", in: list(["/mnt/mmc/b.flac"], total: 3), album: ours) == nil)
        #expect(SyncLinkAlbum.place(of: "/mnt/mmc/b.flac", in: list(["/mnt/mmc/a.flac"], total: 2), album: ours) == nil)
    }

    @Test func aLongMessageSplitsInOrder() {
        // a folder's song needs its path: this one takes two writes, and they make the same message
        let frame = SyncLinkMessage.frame(sequence: 100, command: 0x18, kind: 3,
                                          payload: SyncLinkFolder.play(path + String(repeating: "あ", count: 20), index: 2))
        let writes = SyncLinkMessage.writes(frame, limit: 180)
        #expect(writes.count == 2)
        #expect(writes.allSatisfy { $0.count <= 180 })
        #expect(writes.flatMap { Array($0) } == frame)
    }
}
