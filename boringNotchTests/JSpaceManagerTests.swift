//
//  JSpaceManagerTests.swift
//  boringNotchTests
//
//  The manager against fake transports only: nothing here may reach the real
//  DistributedNotificationCenter, or a test could send killProcess/purgeRAM
//  to the user's running JSpace. Settings are passed in (`enabled:`,
//  `alertsEnabled:`), never read from or written to the user's defaults.
//

import XCTest

@testable import boringNotch

// MARK: - Fakes

private final class FakeToken {}

@MainActor
private final class FakeTransport: JSpaceTransport {
    private(set) var posts: [String] = []
    private var handlers: [ObjectIdentifier: (name: String, handler: @MainActor @Sendable (String) -> Void)] = [:]

    var liveObserverCount: Int { handlers.count }

    func post(_ json: String) { posts.append(json) }

    func observe(_ name: String, _ handler: @escaping @MainActor @Sendable (String) -> Void)
        -> AnyObject
    {
        let token = FakeToken()
        handlers[ObjectIdentifier(token)] = (name, handler)
        return token
    }

    func cancel(_ token: AnyObject) {
        handlers[ObjectIdentifier(token)] = nil
    }

    func deliver(_ name: String, _ json: String) {
        for entry in Array(handlers.values) where entry.name == name { entry.handler(json) }
    }

    func deliverState(cpu: Double, uuid: String? = nil, error: String? = nil) {
        let uuidJSON = uuid.map { #""\#($0)""# } ?? "null"
        let errorJSON = error.map { #""\#($0)""# } ?? "null"
        deliver(
            JSpaceBridgeNames.state,
            #"{"v":1,"uuid":\#(uuidJSON),"error":\#(errorJSON),"state":{"cpu":\#(cpu)}}"#)
    }

    static func request(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]) ?? [:]
    }

    var commands: [String] { posts.map { Self.request($0)["command"] as? String ?? "?" } }
    var lastUUID: String { posts.last.map { Self.request($0)["uuid"] as? String ?? "" } ?? "" }
}

@MainActor
private final class FakeLocator: JSpaceAppLocator {
    var isInstalled = true
    var isRunning = true
    private(set) var openCount = 0
    private var handlers: [ObjectIdentifier: @MainActor @Sendable (Bool) -> Void] = [:]

    var liveObserverCount: Int { handlers.count }

    func observeLaunchAndQuit(_ handler: @escaping @MainActor @Sendable (Bool) -> Void) -> [AnyObject] {
        let token = FakeToken()
        handlers[ObjectIdentifier(token)] = handler
        return [token]
    }

    func cancel(_ tokens: [AnyObject]) {
        for token in tokens { handlers[ObjectIdentifier(token)] = nil }
    }

    func open() { openCount += 1 }

    func launch() {
        isRunning = true
        for handler in Array(handlers.values) { handler(true) }
    }

    func quit() {
        isRunning = false
        for handler in Array(handlers.values) { handler(false) }
    }
}

// MARK: - Tests

@MainActor
final class JSpaceManagerTests: XCTestCase {
    private var transport: FakeTransport!
    private var locator: FakeLocator!
    private var alerts: [JSpaceEventMessage] = []
    private var alertsOn = true

    override func setUp() async throws {
        transport = FakeTransport()
        locator = FakeLocator()
        alerts = []
        alertsOn = true
    }

    private func makeManager(
        leaseInterval: TimeInterval = 60, launchDelay: TimeInterval = 0.01,
        replyTimeout: TimeInterval = 60, staleAfter: TimeInterval = 25
    ) -> JSpaceManager {
        JSpaceManager(
            transport: transport, locator: locator, leaseInterval: leaseInterval,
            launchDelay: launchDelay, replyTimeout: replyTimeout, statusLinger: 60,
            staleAfter: staleAfter,
            alertsEnabled: { [unowned self] _ in self.alertsOn },
            alert: { [unowned self] event in self.alerts.append(event) })
    }

    private func settle(_ seconds: TimeInterval = 0.05) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    // MARK: Lease

    func testDisabledSendsNothing() async {
        let manager = makeManager()
        manager.applySetting(enabled: false)
        await settle()
        XCTAssertEqual(manager.availability, .disabled)
        XCTAssertTrue(transport.posts.isEmpty)
        XCTAssertEqual(transport.liveObserverCount, 0)
    }

    func testSubscribesOnStartAndRenewsEveryInterval() async {
        let manager = makeManager(leaseInterval: 0.1)
        manager.applySetting(enabled: true)
        XCTAssertEqual(manager.availability, .running)
        XCTAssertEqual(transport.liveObserverCount, 2, "state and event")
        // Renewals every 0.1 s: three need ~0.2 s; 0.6 s leaves room for a busy
        // machine running the whole suite (0.35 s was flaky there).
        await settle(0.6)
        let subscribes = transport.commands.filter { $0 == "subscribe" }.count
        XCTAssertGreaterThanOrEqual(subscribes, 3)
        XCTAssertEqual(
            FakeTransport.request(transport.posts[0])["parameters"] as? [String: String],
            ["client": "boring.notch"])
        manager.stop()
    }

    func testStopUnsubscribesAndTearsDown() async {
        let manager = makeManager()
        manager.applySetting(enabled: true)
        await settle()
        manager.stop()
        XCTAssertEqual(transport.commands.last, "unsubscribe")
        XCTAssertEqual(manager.availability, .disabled)
        XCTAssertEqual(transport.liveObserverCount, 0)
        XCTAssertEqual(locator.liveObserverCount, 0)
        let count = transport.posts.count
        manager.stop()
        XCTAssertEqual(transport.posts.count, count, "a second stop sends nothing")
    }

    func testNotRunningWaitsForLaunchThenSubscribes() async {
        locator.isRunning = false
        let manager = makeManager()
        manager.applySetting(enabled: true)
        await settle()
        XCTAssertEqual(manager.availability, .notRunning)
        XCTAssertTrue(transport.posts.isEmpty)
        manager.stop()
        XCTAssertTrue(transport.posts.isEmpty, "no unsubscribe while JSpace is not running")

        manager.applySetting(enabled: true)
        locator.launch()
        XCTAssertEqual(manager.availability, .running)
        await settle()
        XCTAssertEqual(transport.commands, ["subscribe"])
        manager.stop()
    }

    func testNotInstalled() {
        locator.isRunning = false
        locator.isInstalled = false
        let manager = makeManager()
        manager.applySetting(enabled: true)
        XCTAssertEqual(manager.availability, .notInstalled)
        manager.stop()
    }

    // MARK: State and staleness

    func testStateConnectsAndGoesStale() async {
        let manager = makeManager(staleAfter: 0.15)
        manager.applySetting(enabled: true)
        XCTAssertFalse(manager.isConnected)
        XCTAssertNil(manager.state)

        transport.deliverState(cpu: 42)
        XCTAssertTrue(manager.isConnected)
        XCTAssertEqual(manager.state?.cpu, 42)

        await settle(0.3)
        XCTAssertFalse(manager.isConnected, "no state within staleAfter")
        XCTAssertNil(manager.state)

        transport.deliverState(cpu: 43)
        XCTAssertTrue(manager.isConnected)
        manager.stop()
    }

    func testQuitDisconnectsAndDropsTrailingState() async {
        let manager = makeManager()
        manager.applySetting(enabled: true)
        transport.deliverState(cpu: 1)
        locator.quit()
        XCTAssertEqual(manager.availability, .notRunning)
        XCTAssertFalse(manager.isConnected)
        transport.deliverState(cpu: 2)
        XCTAssertFalse(manager.isConnected, "a broadcast after quit is ignored")
        manager.stop()
    }

    func testIgnoresGarbageAndOtherVersions() {
        let manager = makeManager()
        manager.applySetting(enabled: true)
        transport.deliver(JSpaceBridgeNames.state, "nonsense")
        transport.deliver(JSpaceBridgeNames.state, #"{"v":2,"state":{"cpu":1}}"#)
        XCTAssertFalse(manager.isConnected)
        manager.stop()
    }

    // MARK: Actions

    func testActionReplyErrorIsShown() {
        let manager = makeManager()
        manager.applySetting(enabled: true)
        manager.perform(.killProcess(pid: 1, name: "launchd"))
        XCTAssertEqual(transport.commands.last, "killProcess")
        XCTAssertEqual(manager.actionStatus?.phase, .pending)

        transport.deliverState(cpu: 1, uuid: transport.lastUUID, error: "protected")
        XCTAssertEqual(
            manager.actionStatus,
            JSpaceActionStatus(phase: .failed, text: "Tiến trình hệ thống được bảo vệ"))
        manager.stop()
    }

    func testActionSuccessThenActionDoneEvent() {
        let manager = makeManager()
        manager.applySetting(enabled: true)
        manager.perform(.purgeRAM)
        transport.deliverState(cpu: 1, uuid: transport.lastUUID)
        XCTAssertEqual(manager.actionStatus, JSpaceActionStatus(phase: .succeeded, text: "Đã giải phóng RAM"))

        transport.deliver(
            JSpaceBridgeNames.event,
            #"{"v":1,"kind":"actionDone","severity":"info","title":"Đã giải phóng RAM","detail":"+1.2 GB"}"#)
        XCTAssertEqual(
            manager.actionStatus, JSpaceActionStatus(phase: .succeeded, text: "Đã giải phóng RAM · +1.2 GB"))
        XCTAssertTrue(alerts.isEmpty, "actionDone shows in the tab, not as a sneak peek")
        manager.stop()
    }

    func testForeignReplyDoesNotSettleOurAction() {
        let manager = makeManager()
        manager.applySetting(enabled: true)
        manager.perform(.flushDNS)
        transport.deliverState(cpu: 1, uuid: "someone-else", error: "failed")
        XCTAssertEqual(manager.actionStatus?.phase, .pending)
        manager.stop()
    }

    func testActionTimesOut() async {
        let manager = makeManager(replyTimeout: 0.05)
        manager.applySetting(enabled: true)
        manager.perform(.flushDNS)
        await settle(0.2)
        XCTAssertEqual(
            manager.actionStatus, JSpaceActionStatus(phase: .failed, text: JSpaceManager.timeoutText))
        // A late reply no longer changes anything.
        transport.deliverState(cpu: 1, uuid: transport.lastUUID)
        XCTAssertEqual(manager.actionStatus?.phase, .failed)
        manager.stop()
    }

    func testActionsNeedJSpaceRunning() {
        locator.isRunning = false
        let manager = makeManager()
        manager.applySetting(enabled: true)
        manager.perform(.purgeRAM)
        XCTAssertTrue(transport.posts.isEmpty)
        XCTAssertNil(manager.actionStatus)
        manager.openJSpace()
        XCTAssertEqual(locator.openCount, 1)
        manager.stop()
    }

    // MARK: Alerts

    func testEventsBecomeAlertsWhenEnabled() {
        let manager = makeManager()
        manager.applySetting(enabled: true)
        let json = #"{"v":1,"kind":"diskLow","severity":"critical","title":"Ổ đĩa sắp đầy","detail":"9 GB trống"}"#
        transport.deliver(JSpaceBridgeNames.event, json)
        XCTAssertEqual(alerts.map(\.kind), ["diskLow"])
        XCTAssertEqual(manager.currentAlert?.severity, .critical)

        alertsOn = false
        transport.deliver(JSpaceBridgeNames.event, json)
        XCTAssertEqual(alerts.count, 1)
        manager.stop()
        XCTAssertNil(manager.currentAlert)
    }

    func testNoAlertsWhileJSpaceIsNotRunning() {
        locator.isRunning = false
        let manager = makeManager()
        manager.applySetting(enabled: true)
        transport.deliver(
            JSpaceBridgeNames.event, #"{"v":1,"kind":"diskLow","severity":"warning","title":"T"}"#)
        XCTAssertTrue(alerts.isEmpty)
        manager.stop()
    }
}
