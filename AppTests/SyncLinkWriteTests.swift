// SPDX-License-Identifier: GPL-3.0-only
// How pieces go to the Q2 (#22). A piece lost on the way glues the next message onto a broken one,
// which the Q2 reads as bad UTF-8 and can restart on. When the Q2 takes confirmed writes, each piece
// waits for the one before it to be confirmed, so none can go missing unnoticed.
import CoreBluetooth
import Foundation
import Testing
@testable import Q2_Studio

private let a = Data([1]), b = Data([2]), c = Data([3])

@Test func confirmedWritesWhenTheQ2TakesThem() {
    #expect(SyncLinkWrites.type(for: [.write, .writeWithoutResponse]) == .withResponse)
    #expect(SyncLinkWrites.type(for: [.writeWithoutResponse]) == .withoutResponse)
    #expect(SyncLinkWrites.type(for: [.read, .notify]) == nil)
}

@Test func confirmedSendsOnePieceAtATimeInOrder() {
    var q = SyncLinkWrites(type: .withResponse)
    q.add([a, b])
    q.add([c])
    #expect(q.next(canSendWithoutResponse: true) == a)
    #expect(q.next(canSendWithoutResponse: true) == nil, "nothing more until the Q2 confirms")
    q.confirmed()
    #expect(q.next(canSendWithoutResponse: false) == b)
    q.confirmed()
    #expect(q.next(canSendWithoutResponse: false) == c)
    q.confirmed()
    #expect(q.next(canSendWithoutResponse: true) == nil)
    #expect(q.waiting == 0)
}

@Test func unconfirmedWritesGoOnlyWhileIOSTakesThem() {
    var q = SyncLinkWrites(type: .withoutResponse)
    q.add([a, b])
    #expect(q.next(canSendWithoutResponse: false) == nil)
    #expect(q.next(canSendWithoutResponse: true) == a)
    #expect(q.next(canSendWithoutResponse: true) == b)
    #expect(q.next(canSendWithoutResponse: true) == nil)
}

@Test func resetForgetsHalfSentMessages() {
    var q = SyncLinkWrites(type: .withResponse)
    q.add([a, b])
    _ = q.next(canSendWithoutResponse: true)
    q.reset()
    q.add([c])
    #expect(q.next(canSendWithoutResponse: true) == c)
}
