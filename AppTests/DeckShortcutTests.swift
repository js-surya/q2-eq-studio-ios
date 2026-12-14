// SPDX-License-Identifier: GPL-3.0-only
// When Siri's shortcuts can reach a Q2.
import Testing
@testable import Q2_Studio

struct DeckShortcutTests {
    @Test func aShortcutNeedsBluetoothOrASavedDeck() {
        #expect(DeckShortcut.canReach(bluetoothConnected: true, hasWifiLink: false))
        #expect(DeckShortcut.canReach(bluetoothConnected: false, hasWifiLink: true))
        #expect(!DeckShortcut.canReach(bluetoothConnected: false, hasWifiLink: false))
    }
}
