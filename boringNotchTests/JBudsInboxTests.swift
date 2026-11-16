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
        // No mode is announced on a disconnect or a reconnect; those are the
        // connection events' job (see "Connection events" below).
        XCTAssertEqual(
            inbox.accept(message(connected: false), ownRequestIDs: []),
            .updated(announce: nil, connection: .disconnected))
        XCTAssertEqual(
            inbox.accept(message(mode: 2), ownRequestIDs: []),
            .updated(announce: nil, connection: .connected))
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

    // MARK: Connection events

    func testConnectAfterDisconnectAnnouncesConnected() {
        var inbox = JBudsInbox()
        _ = inbox.accept(message(connected: false), ownRequestIDs: [])
        XCTAssertEqual(
            inbox.accept(message(mode: 1), ownRequestIDs: []),
            .updated(announce: nil, connection: .connected))
    }

    func testDisconnectAnnouncesDisconnected() {
        var inbox = JBudsInbox()
        _ = inbox.accept(message(mode: 1), ownRequestIDs: [])
        XCTAssertEqual(
            inbox.accept(message(connected: false), ownRequestIDs: []),
            .updated(announce: nil, connection: .disconnected))
    }

    func testConnectionIsAnnouncedOncePerFlip() {
        var inbox = JBudsInbox()
        _ = inbox.accept(message(mode: 1, batteryLeft: 95), ownRequestIDs: [])
        // A battery change, a repeat, and a reply carrying the same state: no flip.
        XCTAssertEqual(
            inbox.accept(message(mode: 1, batteryLeft: 90), ownRequestIDs: []),
            .updated(announce: nil))
        XCTAssertEqual(
            inbox.accept(message(uuid: "A", mode: 1), ownRequestIDs: ["A"]),
            .updated(announce: nil))
        XCTAssertEqual(
            inbox.accept(message(connected: false), ownRequestIDs: []),
            .updated(announce: nil, connection: .disconnected))
        XCTAssertEqual(
            inbox.accept(message(connected: false), ownRequestIDs: []), .updated(announce: nil))
        XCTAssertEqual(
            inbox.accept(message(uuid: "B", connected: false), ownRequestIDs: ["B"]),
            .updated(announce: nil))
    }

    func testFirstMessageNeverAnnouncesConnection() {
        for connected in [true, false] {
            var inbox = JBudsInbox()
            XCTAssertEqual(
                inbox.accept(message(connected: connected, mode: connected ? 1 : nil), ownRequestIDs: []),
                .updated(announce: nil), "first message, connected: \(connected)")
        }
    }

    func testQuitResetLaunchDoesNotAnnounceConnection() {
        for connected in [true, false] {
            var inbox = JBudsInbox()
            _ = inbox.accept(message(mode: 1), ownRequestIDs: [])
            // J-Buds quits (the manager resets), then launches and posts its first
            // message. Whatever it says, it is not a flip.
            inbox.reset()
            XCTAssertEqual(
                inbox.accept(message(connected: connected, mode: connected ? 2 : nil), ownRequestIDs: []),
                .updated(announce: nil), "first message after launch, connected: \(connected)")
        }
    }

    func testIgnoredMessageDoesNotMoveTheConnection() {
        var inbox = JBudsInbox()
        _ = inbox.accept(message(mode: 1), ownRequestIDs: [])
        XCTAssertEqual(inbox.accept(message(uuid: "X", connected: false), ownRequestIDs: []), .ignored)
        // Had the foreign reply counted, this would be a "connected" flip.
        XCTAssertEqual(
            inbox.accept(message(mode: 1), ownRequestIDs: []), .updated(announce: nil))
    }

    func testConnectionEventWinsOverModeChangeInTheSameMessage() {
        var inbox = JBudsInbox()
        _ = inbox.accept(message(mode: 1), ownRequestIDs: [])
        _ = inbox.accept(message(connected: false), ownRequestIDs: [])
        // The earbuds come back in a different mode: only "connected" is announced.
        // This holds by an invariant (a disconnect clears the confirmed mode), not
        // by a precedence rule, so no test can tell the two apart.
        XCTAssertEqual(
            inbox.accept(message(mode: 2), ownRequestIDs: []),
            .updated(announce: nil, connection: .connected))
        // The new mode is the baseline: the next change announces normally.
        XCTAssertEqual(
            inbox.accept(message(mode: 0), ownRequestIDs: []), .updated(announce: .off))
    }
}
