// SPDX-License-Identifier: GPL-3.0-only
// The volume's slider moves from where it is (#23): a touch at its end must not set the loudest.
import Testing
@testable import Q2_Studio

@Suite struct DeckSliderTests {
    @Test(arguments: [
        (0.33, 0, 0.33),  // a touch that doesn't move, wherever it is
        (0.33, 50, 0.58), (0.33, -50, 0.08),
        (0.33, 400, 1), (0.33, -400, 0),
    ])
    func aDragMovesFromTheLevel(from: Double, by: Double, to: Double) {
        #expect(abs(DeckSliderTrack.dragged(from: from, by: by, width: 200) - to) < 0.0001)
    }

    @Test func noWidthNoMove() {
        #expect(DeckSliderTrack.dragged(from: 0.33, by: 50, width: 0) == 0.33)
    }
}
