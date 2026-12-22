// SPDX-License-Identifier: GPL-3.0-only
// Where the library is read from. Bluetooth browses the copy saved from Deck over Wi-Fi, so with
// Bluetooth on and no copy yet, the Wi-Fi link still saves one: Bluetooth stays connected.
import Foundation
import Testing
@testable import Q2_Studio

private let deck = Q2Link(base: URL(string: "http://q2deck.local:8030")!, key: "abc123")

@Test func wifiReadsTheLibraryWhenItIsTheLinkInUse() {
    #expect(DeckSession.libraryLink(link: deck, wifiOnline: true, bluetooth: false, hasLibrary: true) == deck)
    #expect(DeckSession.libraryLink(link: deck, wifiOnline: false, bluetooth: false, hasLibrary: false) == nil)
}

@Test func bluetoothSavesAFirstLibraryOverWifi() {
    #expect(DeckSession.libraryLink(link: deck, wifiOnline: false, bluetooth: true, hasLibrary: false) == deck)
}

@Test func bluetoothDoesNotRefreshASavedLibrary() {
    #expect(DeckSession.libraryLink(link: deck, wifiOnline: false, bluetooth: true, hasLibrary: true) == nil)
}

@Test func noDeckNoLibrary() {
    #expect(DeckSession.libraryLink(link: nil, wifiOnline: true, bluetooth: true, hasLibrary: false) == nil)
}

// Away from Wi-Fi, covers can't come: with Bluetooth the link, one failure ends the sync, not six slow ones.
@Test func bluetoothGivesUpOnCoversAtTheFirstFailure() {
    #expect(DeckSession.coverFailuresAllowed(bluetooth: true) == 1)
    #expect(DeckSession.coverFailuresAllowed(bluetooth: false) == 6)
}
