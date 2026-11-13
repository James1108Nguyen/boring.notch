//
//  JBudsInboxTests.swift
//  boringNotchTests
//

import XCTest

@testable import boringNotch

final class JBudsInboxTests: XCTestCase {
    private func message(
        uuid: String? = nil, pending: Bool = false, error: String? = nil,
        errorMessage: String? = nil, connected: Bool = true, mode: Int? = nil,
        batteryLeft: Int? = nil
    ) -> JBudsStateMessage {
        JBudsStateMessage(
            v: 1, uuid: uuid, pending: pending, error: error, errorMessage: errorMessage,
            state: JBudsState(
                connected: connected, noiseMode: mode, batteryLeft: batteryLeft))
    }

    func testFirstMessageNeverAnnounces() {
        var inbox = JBudsInbox()
        XCTAssertEqual(
            inbox.accept(message(mode: 1), ownRequestIDs: []), .updated(announce: nil))
        XCTAssertEqual(inbox.state?.mode, .anc)
    }

    func testConfirmedChangeAnnouncesOnce() {
        var inbox = JBudsInbox()
        _ = inbox.accept(message(mode: 1), ownRequestIDs: [])
        XCTAssertEqual(
            inbox.accept(message(mode: 2), ownRequestIDs: []), .updated(announce: .ambient))
        XCTAssertEqual(
            inbox.accept(message(mode: 2), ownRequestIDs: []), .updated(announce: nil))
    }

    func testPendingDoesNotAnnounce() {
        var inbox = JBudsInbox()
        _ = inbox.accept(message(mode: 1), ownRequestIDs: [])
        XCTAssertEqual(
            inbox.accept(message(pending: true, mode: 2), ownRequestIDs: []),
            .updated(announce: nil))
        XCTAssertTrue(inbox.pending)
        XCTAssertEqual(
            inbox.accept(message(pending: false, mode: 2), ownRequestIDs: []),
            .updated(announce: .ambient))
        XCTAssertFalse(inbox.pending)
    }

    func testBatteryOnlyChangeDoesNotAnnounce() {
        var inbox = JBudsInbox()
        _ = inbox.accept(message(mode: 1, batteryLeft: 95), ownRequestIDs: [])
        XCTAssertEqual(
            inbox.accept(message(mode: 1, batteryLeft: 90), ownRequestIDs: []),
            .updated(announce: nil))
        XCTAssertEqual(inbox.state?.batteryLeft, 90)
    }

    func testReconnectDoesNotAnnounce() {
        var inbox = JBudsInbox()
        _ = inbox.accept(message(mode: 1), ownRequestIDs: [])
        XCTAssertEqual(
            inbox.accept(message(connected: false), ownRequestIDs: []), .updated(announce: nil))
        XCTAssertEqual(
            inbox.accept(message(mode: 2), ownRequestIDs: []), .updated(announce: nil))
    }

    func testForeignReplyIsIgnored() {
        var inbox = JBudsInbox()
        _ = inbox.accept(message(mode: 1), ownRequestIDs: [])
        XCTAssertEqual(inbox.accept(message(uuid: "X", mode: 0), ownRequestIDs: []), .ignored)
        XCTAssertEqual(inbox.state?.mode, .anc)
    }

    func testOwnReplyUpdatesStateButNotPending() {
        var inbox = JBudsInbox()
        _ = inbox.accept(message(pending: true, mode: 1), ownRequestIDs: [])
        XCTAssertTrue(inbox.pending)
        let outcome = inbox.accept(message(uuid: "A", pending: false, mode: 1), ownRequestIDs: ["A"])
        XCTAssertEqual(outcome, .updated(announce: nil))
        XCTAssertTrue(inbox.pending)
    }

    func testReplyAndBroadcastAnnounceOnce() {
        var inbox = JBudsInbox()
        _ = inbox.accept(message(mode: 1), ownRequestIDs: [])
        XCTAssertEqual(
            inbox.accept(message(uuid: "A", mode: 2), ownRequestIDs: ["A"]),
            .updated(announce: .ambient))
        XCTAssertEqual(
            inbox.accept(message(mode: 2), ownRequestIDs: ["A"]), .updated(announce: nil))
    }

    func testErrorReplySetsLastError() {
        var inbox = JBudsInbox()
        _ = inbox.accept(
            message(
                uuid: "A", error: "notConnected", errorMessage: "not connected", connected: false),
            ownRequestIDs: ["A"])
        XCTAssertEqual(inbox.lastError, "not connected")
        _ = inbox.accept(message(uuid: "B", mode: 1), ownRequestIDs: ["A", "B"])
        XCTAssertNil(inbox.lastError)
    }

    func testResetClearsEverything() {
        var inbox = JBudsInbox()
        _ = inbox.accept(message(pending: true, mode: 1), ownRequestIDs: [])
        _ = inbox.accept(
            message(uuid: "A", error: "timeout", connected: true, mode: 1), ownRequestIDs: ["A"])
        inbox.reset()
        XCTAssertNil(inbox.state)
        XCTAssertFalse(inbox.pending)
        XCTAssertNil(inbox.lastError)
        // The confirmed mode is gone too: the next message must not announce.
        XCTAssertEqual(
            inbox.accept(message(mode: 2), ownRequestIDs: []), .updated(announce: nil))
    }
}
