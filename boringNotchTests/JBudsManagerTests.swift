//
//  JBudsManagerTests.swift
//  boringNotchTests
//

import Defaults
import XCTest

@testable import boringNotch

// MARK: - Fakes

private final class FakeToken {}

@MainActor
private final class EventLog {
    var events: [String] = []
}

@MainActor
private final class FakeTransport: JBudsTransport {
    let log: EventLog
    private(set) var posts: [String] = []
    private(set) var cancelled: [ObjectIdentifier] = []
    private var handlers: [ObjectIdentifier: @MainActor @Sendable (String) -> Void] = [:]
    private var issued: [FakeToken] = []

    init(log: EventLog) { self.log = log }

    var liveObserverCount: Int { handlers.count }
    var allTokensCancelled: Bool {
        issued.allSatisfy { cancelled.contains(ObjectIdentifier($0)) }
    }

    func post(_ json: String) {
        posts.append(json)
        log.events.append("transport.post:\(Self.command(of: json))")
    }

    func observe(_ handler: @escaping @MainActor @Sendable (String) -> Void) -> AnyObject {
        let token = FakeToken()
        issued.append(token)
        handlers[ObjectIdentifier(token)] = handler
        log.events.append("transport.observe")
        return token
    }

    func cancel(_ token: AnyObject) {
        cancelled.append(ObjectIdentifier(token))
        handlers[ObjectIdentifier(token)] = nil
    }

    /// Delivers a message as if J-Buds had posted it.
    func deliver(_ json: String) {
        for handler in Array(handlers.values) { handler(json) }
    }

    static func request(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]) ?? [:]
    }

    static func command(of json: String) -> String {
        request(json)["command"] as? String ?? "?"
    }

    var lastRequest: [String: Any] { posts.last.map(Self.request) ?? [:] }
    var lastUUID: String { lastRequest["uuid"] as? String ?? "" }
}

@MainActor
private final class FakeLocator: JBudsAppLocator {
    let log: EventLog
    let isInstalled = true
    var isRunning = true
    private var handlers: [ObjectIdentifier: @MainActor @Sendable (Bool) -> Void] = [:]
    private var issued: [FakeToken] = []

    init(log: EventLog) { self.log = log }

    var liveObserverCount: Int { handlers.count }
    var allTokensCancelled: Bool { !issued.isEmpty && handlers.isEmpty }

    func observeLaunchAndQuit(_ handler: @escaping @MainActor @Sendable (Bool) -> Void) -> [AnyObject] {
        log.events.append("locator.observe")
        let tokens = [FakeToken(), FakeToken()]
        issued += tokens
        for token in tokens { handlers[ObjectIdentifier(token)] = handler }
        return tokens
    }

    func cancel(_ tokens: [AnyObject]) {
        for token in tokens { handlers[ObjectIdentifier(token)] = nil }
    }

    func open() {}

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
final class JBudsManagerTests: XCTestCase {
    private var savedShowHUD = true
    private var savedShowConnection = false

    private var log: EventLog!
    private var transport: FakeTransport!
    private var locator: FakeLocator!
    private var manager: JBudsManager!
    private var hudCalls: [JBudsHUDEvent] = []

    override func setUp() async throws {
        try await super.setUp()
        savedShowHUD = Defaults[.jbudsShowHUD]
        savedShowConnection = Defaults[.jbudsShowConnection]
        // The host app's own JBudsManager.shared follows `jbudsIntegration`, so
        // no test touches that key or `shared`: tests drive injected managers
        // and call applySetting(enabled:) with the flag.
        Defaults[.jbudsShowHUD] = true
        // Connection HUDs are opt-in; most tests here exercise them.
        Defaults[.jbudsShowConnection] = true
        hudCalls = []
        makeManager()
    }

    override func tearDown() async throws {
        manager?.stop()
        manager = nil
        Defaults[.jbudsShowHUD] = savedShowHUD
        Defaults[.jbudsShowConnection] = savedShowConnection
        try await super.tearDown()
    }

    private func makeManager(
        replyTimeout: ((JBudsRequest) -> TimeInterval)? = nil, launchDelay: TimeInterval = 0.05,
        pendingBound: TimeInterval = 15, connectionSettle: TimeInterval = 0.3
    ) {
        log = EventLog()
        transport = FakeTransport(log: log)
        locator = FakeLocator(log: log)
        let hud: @MainActor (JBudsHUDEvent) -> Void = { [unowned self] event in
            self.hudCalls.append(event)
        }
        if let replyTimeout {
            manager = JBudsManager(
                transport: transport, locator: locator, replyTimeout: replyTimeout,
                launchDelay: launchDelay, pendingBound: pendingBound,
                connectionSettle: connectionSettle, hud: hud)
        } else {
            manager = JBudsManager(
                transport: transport, locator: locator, launchDelay: launchDelay,
                pendingBound: pendingBound, connectionSettle: connectionSettle, hud: hud)
        }
    }

    private func stateJSON(
        mode: Int = 1, connected: Bool = true, pending: Bool = false, uuid: String? = nil,
        error: String? = nil
    ) -> String {
        var parts = [
            "\"pending\":\(pending)",
            "\"state\":{\"connected\":\(connected),\"noiseMode\":\(mode)}", "\"v\":1",
        ]
        if let uuid { parts.append("\"uuid\":\"\(uuid)\"") }
        if let error { parts.append("\"error\":\"\(error)\"") }
        return "{" + parts.joined(separator: ",") + "}"
    }

    /// Starts while running and answers the initial getState, so there is a
    /// confirmed baseline mode.
    private func startWithBaseline(mode: Int = 1) {
        manager.start()
        transport.deliver(stateJSON(mode: mode, uuid: transport.lastUUID))
    }

    func testDisabledInstallsNothing() {
        manager.applySetting(enabled: false)
        XCTAssertEqual(transport.liveObserverCount, 0)
        XCTAssertEqual(locator.liveObserverCount, 0)
        XCTAssertEqual(transport.posts.count, 0)
        XCTAssertEqual(manager.availability, .disabled)
    }

    func testEnablingSettingStarts() {
        manager.applySetting(enabled: true)
        XCTAssertEqual(transport.liveObserverCount, 1)
        XCTAssertEqual(locator.liveObserverCount, 2)
        XCTAssertEqual(manager.availability, .running)
        XCTAssertEqual(transport.posts.count, 1)

        manager.applySetting(enabled: false)
        XCTAssertEqual(transport.liveObserverCount, 0)
        XCTAssertEqual(locator.liveObserverCount, 0)
        XCTAssertEqual(manager.availability, .disabled)
    }

    func testStartWhileRunningObservesBeforeGetState() {
        manager.start()
        XCTAssertEqual(
            log.events, ["transport.observe", "locator.observe", "transport.post:getState"])
        XCTAssertEqual(manager.availability, .running)
    }

    func testStartWhenNotRunningPostsNothing() {
        locator.isRunning = false
        manager.start()
        XCTAssertEqual(manager.availability, .notRunning)
        XCTAssertEqual(transport.posts.count, 0)
    }

    func testLaunchWaitsForReadyBroadcast() {
        locator.isRunning = false
        manager.start()
        locator.launch()
        XCTAssertEqual(transport.posts.count, 0)

        transport.deliver(stateJSON(mode: 2, connected: true))
        XCTAssertEqual(manager.state?.mode, .ambient)
        XCTAssertEqual(manager.availability, .running)
    }

    func testSelectPostsWireNameAndSetsPending() {
        startWithBaseline()
        manager.select(.ambient)
        XCTAssertEqual(transport.posts.count, 2)
        XCTAssertEqual(transport.lastRequest["command"] as? String, "setNoiseMode")
        XCTAssertEqual(transport.lastRequest["parameters"] as? [String: String], ["mode": "ambient"])
        XCTAssertEqual(manager.pendingTarget, .ambient)
    }

    func testConfirmedChangeFiresHUDAndClearsPending() {
        startWithBaseline(mode: 1)
        manager.select(.ambient)
        // J-Buds first announces the change in flight, then the confirmation.
        transport.deliver(stateJSON(mode: 1, pending: true))
        XCTAssertEqual(manager.pendingTarget, .ambient)
        XCTAssertTrue(hudCalls.isEmpty)

        transport.deliver(stateJSON(mode: 2))
        XCTAssertEqual(hudCalls, [.mode(.ambient)])
        XCTAssertNil(manager.pendingTarget)
    }

    func testHUDSuppressedWhenSettingOff() {
        Defaults[.jbudsShowHUD] = false
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(mode: 2))
        XCTAssertTrue(hudCalls.isEmpty)
        XCTAssertEqual(manager.state?.mode, .ambient)
    }

    // MARK: Connection announcements

    /// The hold `makeManager` injects is 0.3 s. `insideHold` is well within it
    /// and `pastHold` well beyond it, so neither is a close call.
    private func insideHold() async throws {
        try await Task.sleep(for: .milliseconds(100))
    }

    private func pastHold() async throws {
        try await Task.sleep(for: .milliseconds(500))
    }

    func testDefaultHoldCoversJBudsOwnReconnects() {
        // Mic change waits 2.5 s, the Reconnect button and wake 1 s, each plus the
        // handshake; 4 s covers them. Lowering this brings the spurious pair back.
        XCTAssertEqual(JBudsManager.defaultConnectionSettle, 4)
        XCTAssertGreaterThan(JBudsManager.defaultConnectionSettle, 2.5)
    }

    func testDisconnectAnnouncesOnlyAfterTheHold() async throws {
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(connected: false))
        // Held back: a clean J-Buds quit posts the same broadcast, and J-Buds
        // reconnects itself after some settings. Nothing yet, well inside the hold.
        try await insideHold()
        XCTAssertTrue(hudCalls.isEmpty)
        try await pastHold()
        XCTAssertEqual(hudCalls, [.connection(.disconnected)])
        XCTAssertEqual(manager.state?.connected, false)
    }

    func testConnectAnnouncesAtOnceAndWinsOverTheModeChange() async throws {
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(connected: false))
        try await pastHold()
        // The earbuds come back in another mode: one HUD, the connection, no mode HUD.
        transport.deliver(stateJSON(mode: 2))
        XCTAssertEqual(hudCalls, [.connection(.disconnected), .connection(.connected)])
    }

    func testReconnectWithinTheHoldShowsNothing() async throws {
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(connected: false))
        try await insideHold()
        transport.deliver(stateJSON(mode: 1))
        try await pastHold()
        // Neither "Disconnected" nor "Connected": J-Buds' own reconnect after a
        // Mic change, the Reconnect button or a wake looks like this.
        XCTAssertTrue(hudCalls.isEmpty)
        XCTAssertEqual(manager.state?.connected, true)
        // And the next real disconnect still announces, then its reconnect.
        transport.deliver(stateJSON(connected: false))
        try await pastHold()
        XCTAssertEqual(hudCalls, [.connection(.disconnected)])
        transport.deliver(stateJSON(mode: 1))
        XCTAssertEqual(hudCalls, [.connection(.disconnected), .connection(.connected)])
    }

    func testDisconnectLongerThanTheHoldIsShownThenItsReconnectIsToo() async throws {
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(connected: false))
        try await pastHold()
        XCTAssertEqual(hudCalls, [.connection(.disconnected)])
        transport.deliver(stateJSON(mode: 1))
        XCTAssertEqual(hudCalls, [.connection(.disconnected), .connection(.connected)])
    }

    func testConnectAfterAKnownDisconnectWhileRunningIsAnnounced() async throws {
        // J-Buds was already running with the earbuds away (first message, no
        // announcement); the earbuds then connect. No "Disconnected" was shown,
        // but this is a real connect, not a blip.
        manager.start()
        transport.deliver(stateJSON(connected: false, uuid: transport.lastUUID))
        try await pastHold()
        XCTAssertTrue(hudCalls.isEmpty)
        transport.deliver(stateJSON(mode: 1))
        XCTAssertEqual(hudCalls, [.connection(.connected)])
    }

    func testReconnectsFlappingInsideTheHoldShowOnlyTheLastDisconnect() async throws {
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(connected: false))
        transport.deliver(stateJSON(mode: 1))
        transport.deliver(stateJSON(connected: false))
        try await insideHold()
        XCTAssertTrue(hudCalls.isEmpty)
        try await pastHold()
        XCTAssertEqual(hudCalls, [.connection(.disconnected)])
    }

    func testFirstMessageNeverAnnouncesConnection() async throws {
        manager.start()
        transport.deliver(stateJSON(connected: false, uuid: transport.lastUUID))
        try await pastHold()
        XCTAssertTrue(hudCalls.isEmpty)

        makeManager()
        startWithBaseline(mode: 1)
        try await pastHold()
        XCTAssertTrue(hudCalls.isEmpty)
    }

    func testQuitDuringTheHoldShowsNothing() async throws {
        startWithBaseline(mode: 1)
        // A clean quit: J-Buds posts a disconnected state while still alive, and
        // the notch learns it is gone a moment later.
        transport.deliver(stateJSON(connected: false))
        locator.quit()
        XCTAssertEqual(manager.availability, .notRunning)
        try await pastHold()
        XCTAssertTrue(hudCalls.isEmpty)
    }

    func testQuitAndRelaunchNeverAnnounceConnection() async throws {
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(connected: false))
        locator.quit()
        locator.launch()
        // J-Buds' first message after launch is not a flip either.
        transport.deliver(stateJSON(mode: 1))
        try await pastHold()
        XCTAssertTrue(hudCalls.isEmpty)
        XCTAssertEqual(manager.availability, .running)
    }

    func testRelaunchWithEarbudsAwayDoesNotAnnounceTheOldDisconnect() async throws {
        // J-Buds' first message after a launch is a disconnected state. Only the
        // hold's cancel in `forgetEverything` keeps the pre-quit disconnect from
        // being announced on top of it (the fire-time guard alone would pass).
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(connected: false))
        locator.quit()
        locator.launch()
        transport.deliver(stateJSON(connected: false))
        try await pastHold()
        XCTAssertTrue(hudCalls.isEmpty)
    }

    func testStopDuringTheHoldShowsNothing() async throws {
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(connected: false))
        manager.stop()
        try await pastHold()
        XCTAssertTrue(hudCalls.isEmpty)
    }

    func testStopThenRestartDuringTheHoldDoesNotAnnounceTheOldDisconnect() async throws {
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(connected: false))
        manager.stop()
        manager.applySetting(enabled: true)
        transport.deliver(stateJSON(connected: false))
        try await pastHold()
        XCTAssertTrue(hudCalls.isEmpty)
    }

    func testConnectionHUDSuppressedWhenSettingOff() async throws {
        Defaults[.jbudsShowHUD] = false
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(connected: false))
        try await pastHold()
        transport.deliver(stateJSON(mode: 1))
        XCTAssertTrue(hudCalls.isEmpty)
    }

    func testConnectionHUDOffByDefaultButModeChangeStillShows() async throws {
        XCTAssertFalse(Defaults.Keys.jbudsShowConnection.defaultValue)
        Defaults[.jbudsShowConnection] = false
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(connected: false))
        try await pastHold()
        transport.deliver(stateJSON(mode: 1))
        XCTAssertTrue(hudCalls.isEmpty)
        transport.deliver(stateJSON(mode: 2))
        XCTAssertEqual(hudCalls, [.mode(.ambient)])
    }

    func testSettingTurnedOffDuringTheSettleDelaySuppressesTheDisconnectHUD() async throws {
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(connected: false))
        Defaults[.jbudsShowHUD] = false
        try await pastHold()
        XCTAssertTrue(hudCalls.isEmpty)
    }

    func testNoReplyTimesOut() async throws {
        makeManager(replyTimeout: { _ in 0.1 })
        manager.start()
        manager.select(.ambient)
        XCTAssertEqual(manager.pendingTarget, .ambient)
        XCTAssertNil(manager.lastError)

        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(manager.lastError, "J-Buds did not answer")
        XCTAssertNil(manager.pendingTarget)
    }

    func testQuitClearsStateAndPending() {
        startWithBaseline(mode: 1)
        manager.select(.ambient)
        locator.quit()
        XCTAssertNil(manager.state)
        XCTAssertNil(manager.pendingTarget)
        XCTAssertEqual(manager.availability, .notRunning)
    }

    func testStopCancelsObservers() {
        manager.start()
        manager.stop()
        XCTAssertTrue(transport.allTokensCancelled)
        XCTAssertEqual(transport.liveObserverCount, 0)
        XCTAssertTrue(locator.allTokensCancelled)
        XCTAssertEqual(locator.liveObserverCount, 0)
    }

    func testNothingPostedWhenNotRunning() {
        locator.isRunning = false
        manager.start()
        manager.select(.off)
        manager.refresh()
        manager.showPanel()
        XCTAssertEqual(transport.posts.count, 0)
        XCTAssertNil(manager.pendingTarget)
    }

    func testReplyCancelsDeadline() async throws {
        makeManager(replyTimeout: { _ in 0.1 })
        manager.start()
        transport.deliver(stateJSON(uuid: transport.lastUUID))
        manager.select(.ambient)
        transport.deliver(stateJSON(mode: 2, uuid: transport.lastUUID))

        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(manager.lastError)
        XCTAssertNil(manager.pendingTarget)
        XCTAssertEqual(manager.state?.mode, .ambient)
    }

    func testLateDisconnectedAfterQuitStaysNotRunning() {
        startWithBaseline()
        locator.quit()
        transport.deliver(stateJSON(connected: false))
        XCTAssertEqual(manager.availability, .notRunning)
        XCTAssertNil(manager.state)
    }

    func testDisconnectedReadyBroadcastPromotesWhenRunning() {
        locator.isRunning = false
        manager.start()
        locator.isRunning = true
        transport.deliver(stateJSON(connected: false))
        XCTAssertEqual(manager.availability, .running)
    }

    func testLaunchPostsDelayedGetState() async throws {
        locator.isRunning = false
        manager.start()
        locator.launch()
        XCTAssertEqual(transport.posts.count, 0)
        XCTAssertEqual(manager.availability, .notRunning)

        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(transport.posts.count, 1)
        XCTAssertEqual(transport.lastRequest["command"] as? String, "getState")
        // Its reply brings the notch back even though the ready post was missed.
        transport.deliver(stateJSON(connected: false, uuid: transport.lastUUID))
        XCTAssertEqual(manager.availability, .running)
    }

    func testRefreshTimeoutKeepsPendingModeChange() async throws {
        makeManager(replyTimeout: { $0.command == "getState" ? 0.1 : 5 })
        startWithBaseline()
        manager.select(.ambient)
        manager.refresh()

        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(manager.lastError, "J-Buds did not answer")
        XCTAssertEqual(manager.pendingTarget, .ambient)
    }

    func testTimeoutErrorSurvivesNewRequestUntilAnswered() async throws {
        makeManager(replyTimeout: { _ in 0.1 })
        manager.start()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(manager.lastError, "J-Buds did not answer")

        manager.refresh()
        XCTAssertEqual(manager.lastError, "J-Buds did not answer")
        transport.deliver(stateJSON(uuid: transport.lastUUID))
        XCTAssertNil(manager.lastError)
    }

    func testExpiredRequestLeavesLedger() async throws {
        makeManager(replyTimeout: { _ in 0.1 })
        manager.start()
        let expired = transport.lastUUID
        try await Task.sleep(for: .milliseconds(300))

        transport.deliver(stateJSON(mode: 2, uuid: expired))
        XCTAssertNil(manager.state)
    }

    // MARK: Pending from outside the notch, and the notch's own pending

    func testOwnGetStateReplyDoesNotClearPendingTarget() {
        startWithBaseline(mode: 1)
        manager.select(.ambient)
        // The picker's refresh was answered before J-Buds' first pending broadcast.
        manager.refresh()
        transport.deliver(stateJSON(mode: 1, uuid: transport.lastUUID))
        XCTAssertEqual(manager.pendingTarget, .ambient)

        // The reply to the mode request itself settles it.
        let modeRequest = transport.posts.compactMap { json -> String? in
            FakeTransport.command(of: json) == "setNoiseMode"
                ? FakeTransport.request(json)["uuid"] as? String : nil
        }.first
        transport.deliver(stateJSON(mode: 2, uuid: modeRequest))
        XCTAssertNil(manager.pendingTarget)
    }

    func testExternalPendingFollowsBroadcastsOnly() {
        startWithBaseline(mode: 1)
        XCTAssertFalse(manager.externalPending)

        transport.deliver(stateJSON(mode: 2, pending: true))
        XCTAssertTrue(manager.externalPending)
        XCTAssertNil(manager.pendingTarget)

        // A reply carries pending false but is not a broadcast: it must not end it.
        manager.refresh()
        transport.deliver(stateJSON(mode: 2, uuid: transport.lastUUID))
        XCTAssertTrue(manager.externalPending)

        transport.deliver(stateJSON(mode: 2))
        XCTAssertFalse(manager.externalPending)
    }

    func testExternalPendingIsBounded() async throws {
        makeManager(pendingBound: 0.1)
        startWithBaseline(mode: 1)
        // The trailing pending:false broadcast is dropped.
        transport.deliver(stateJSON(mode: 2, pending: true))
        XCTAssertTrue(manager.externalPending)

        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(manager.externalPending)
    }

    func testExternalPendingClearsOnQuit() {
        startWithBaseline(mode: 1)
        transport.deliver(stateJSON(mode: 2, pending: true))
        locator.quit()
        XCTAssertFalse(manager.externalPending)
    }

    func testProbeTimeoutWhileRunningShowsNoError() async throws {
        makeManager(replyTimeout: { _ in 0.2 }, launchDelay: 0.02)
        locator.isRunning = false
        manager.start()
        locator.launch()
        try await Task.sleep(for: .milliseconds(80))  // the probe is out (launchDelay 0.02)
        XCTAssertEqual(transport.lastRequest["command"] as? String, "getState")

        // J-Buds' ready broadcast arrives, but the probe is never answered.
        transport.deliver(stateJSON(mode: 1))
        XCTAssertEqual(manager.availability, .running)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(manager.lastError)
    }
}
