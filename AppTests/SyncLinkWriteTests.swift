// SPDX-License-Identifier: GPL-3.0-only
// How pieces go to the Q2 (#22). A piece lost on the way glues the next message onto a broken one,
// which the Q2 reads as bad UTF-8 and can restart on. Once set up, when the Q2 takes confirmed writes,
// each piece waits for the one before it. Setup keeps the unconfirmed writes it was proven with, since a
// link dropped mid-setup restarts the Q2.
import CoreBluetooth
import Foundation
import Testing
@testable import Q2_Studio

private let a = Data([1]), b = Data([2]), c = Data([3]), x = Data([9])

@Test func confirmedWritesWhenTheQ2TakesThem() {
    #expect(SyncLinkWrites.canConfirm([.write, .writeWithoutResponse]) == true)
    #expect(SyncLinkWrites.canConfirm([.writeWithoutResponse]) == false)
    #expect(SyncLinkWrites.canConfirm([.read, .notify]) == nil)
}

@Test func setupStaysUnconfirmed() {
    var q = SyncLinkWrites(canConfirm: true)
    #expect(q.type == .withoutResponse)
    q.add([a, b])
    #expect(q.next(canSendWithoutResponse: false) == nil)
    #expect(q.next(canSendWithoutResponse: true) == a)
    #expect(q.next(canSendWithoutResponse: true) == b)
}

@Test func confirmedOnlyOnceNothingWaits() {
    var q = SyncLinkWrites(canConfirm: true)
    q.add([a])
    q.confirmWhenIdle()
    #expect(q.type == .withoutResponse, "a message is half-way")
    _ = q.next(canSendWithoutResponse: true)
    q.confirmWhenIdle()
    #expect(q.type == .withResponse)
    var never = SyncLinkWrites(canConfirm: false)
    never.confirmWhenIdle()
    #expect(never.type == .withoutResponse)
}

@Test func confirmedSendsOnePieceAtATimeInOrder() {
    var q = SyncLinkWrites(canConfirm: true)
    q.confirmWhenIdle()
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

@Test func aFailedPieceDropsTheRestOfItsMessage() {
    var q = SyncLinkWrites(canConfirm: true)
    q.confirmWhenIdle()
    q.add([x])
    _ = q.next(canSendWithoutResponse: true)
    q.confirmed()
    q.add([a, b])
    q.add([c])
    #expect(q.next(canSendWithoutResponse: true) == a)
    q.failed()
    #expect(q.type == .withResponse)
    #expect(q.next(canSendWithoutResponse: true) == c, "b would end a message the Q2 never got whole")
}

@Test func aFirstConfirmedWriteThatFailsGoesBackToUnconfirmed() {
    var q = SyncLinkWrites(canConfirm: true)
    q.confirmWhenIdle()
    q.add([a, b])
    #expect(q.next(canSendWithoutResponse: true) == a)
    q.failed()
    #expect(q.type == .withoutResponse)
    #expect(q.next(canSendWithoutResponse: true) == a, "the whole message again")
    #expect(q.next(canSendWithoutResponse: true) == b)
    q.confirmWhenIdle()
    #expect(q.type == .withoutResponse, "for the rest of this link")
}

@Test func resetForgetsHalfSentMessages() {
    var q = SyncLinkWrites(canConfirm: true)
    q.confirmWhenIdle()
    q.add([a, b])
    _ = q.next(canSendWithoutResponse: true)
    q.reset()
    q.add([c])
    #expect(q.next(canSendWithoutResponse: true) == c)
}
