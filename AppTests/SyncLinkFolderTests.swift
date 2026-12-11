// SPDX-License-Identifier: GPL-3.0-only
// Folder play over SyncLink (#17): the BrowsePath request, reading the Q2's listing for the song's place
// in it, and the type-16 play request. The bytes are those a Q2 (V1.39 stock SyncLink, Q2 Pod) took and
// answered: browsing "/mnt/mmc/musics/Pink Floyd" listed its 8 songs, and playing the third as a folder
// song gave "2 of 8".
import Foundation
import Testing
@testable import Q2_Studio

private let folder = "/mnt/mmc/musics/Pink Floyd"
private let songs = ["03 - On the Run", "04 - Time", "05 - The Great Gig in the Sky", "06 - Money",
                     "07 - Us and Them", "08 - Any Colour You Like", "09 - Brain Damage", "10 - Eclipse"]
    .map { "\(folder)/\($0).flac" }

/// A BrowsePathResp as the Q2 sends it: how many items the folder has, its path, then the page's items.
private func listing(total: Int64, _ paths: [String]) -> [UInt8] {
    SyncLinkMessage.number(1, UInt64(bitPattern: total)) + SyncLinkMessage.string(2, folder)
        + paths.flatMap { path in
            SyncLinkMessage.blob(3, SyncLinkMessage.number(1, 8)
                + SyncLinkMessage.string(2, String(path.split(separator: "/").last ?? ""))
                + SyncLinkMessage.string(3, path))
        }
}

@Suite struct SyncLinkFolderTests {
    @Test func theBrowseRequestAsksForTheDirectoryListing() {
        let request = SyncLinkFolder.browse(folder, offset: 0)
        #expect(SyncLinkMessage.integer(1, in: request) == 0)
        #expect(SyncLinkMessage.integer(2, in: request) == UInt64(SyncLinkFolder.pageSize))
        #expect(SyncLinkMessage.integer(3, in: request) == 4)  // a directory; 1 would be a playlist file
        #expect(SyncLinkMessage.text(4, in: request) == folder)
        #expect(SyncLinkMessage.integer(1, in: SyncLinkFolder.browse(folder, offset: -3)) == 0)
    }

    @Test func thePlayRequestIsTheOneTheQ2Took() {
        // 08 10: type 16, a folder song; 1a 5a: the path; 20 02: its index in the listing
        let path = "\(folder)/05 - Pink Floyd - The Great Gig in the Sky (2023 Remaster).flac"
        let took = "08101a5a" + Data(path.utf8).map { String(format: "%02x", $0) }.joined() + "2002"
        #expect(SyncLinkFolder.play(path, index: 2).map { String(format: "%02x", $0) }.joined() == took)
    }

    @Test func theSongsPlaceInTheListing() {
        #expect(SyncLinkFolder.step(listing(total: 8, songs), path: songs[2], offset: 0) == .play(index: 2))
        #expect(SyncLinkFolder.step(listing(total: 8, songs), path: songs[0], offset: 0) == .play(index: 0))
    }

    @Test func subfoldersCountInTheIndex() {
        // the Q2 plays the listing's entry at the index, folders included
        let page = SyncLinkMessage.number(1, 2)
            + SyncLinkMessage.blob(3, SyncLinkMessage.number(1, 4) + SyncLinkMessage.string(3, "\(folder)/Live"))
            + SyncLinkMessage.blob(3, SyncLinkMessage.number(1, 8) + SyncLinkMessage.string(3, songs[0]))
        #expect(SyncLinkFolder.step(page, path: songs[0], offset: 0) == .play(index: 1))
    }

    @Test func aLaterPageIsAskedForAndCounted() {
        let first = listing(total: 150, (0..<100).map { "\(folder)/a\($0).flac" })
        #expect(SyncLinkFolder.step(first, path: "\(folder)/b.flac", offset: 0) == .next(offset: 100))
        let second = listing(total: 150, (0..<49).map { "\(folder)/a\($0 + 100).flac" } + ["\(folder)/b.flac"])
        #expect(SyncLinkFolder.step(second, path: "\(folder)/b.flac", offset: 100) == .play(index: 149))
    }

    @Test func notListedFallsBackToTheSearch() {
        // stock's answer when it lists nothing: -1
        #expect(SyncLinkFolder.step(listing(total: -1, []), path: songs[0], offset: 0) == .missing)
        // the count alone, no items
        #expect(SyncLinkFolder.step(listing(total: 8, []), path: songs[0], offset: 0) == .missing)
        // the last page without the song (the card changed since Deck read it)
        #expect(SyncLinkFolder.step(listing(total: 8, songs), path: "\(folder)/gone.flac", offset: 0) == .missing)
        #expect(SyncLinkFolder.step([], path: songs[0], offset: 0) == .missing)
    }
}
