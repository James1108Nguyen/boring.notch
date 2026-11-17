//
//  JBudsManager.swift
//  boringNotch
//
//  Follows and controls the J-Buds app (the user's own menu bar app for the
//  EarFun Air Pro 4 earbuds) over its DistributedNotificationCenter bridge.
//  BetterDisplayManager is the model: the same distributed-notification
//  request/observe pattern, an @Observable manager, and events out to the
//  notch only through an injected closure (the default HUD is wired where the
//  earbuds sneak-peek type exists).
//
//  Sandbox rule: this app is sandboxed, and a sandboxed sender must post with
//  `userInfo: nil`; the JSON therefore travels in the notification's `object`
//  string, which is what the bridge already does. Observing is by explicit
//  name only (the sandbox blocks registering for all names), and both apps are
//  agents, so requests are posted with `deliverImmediately: true`, because
//  delivery is otherwise suspended while an app is inactive.
//  https://developer.apple.com/documentation/foundation/distributednotificationcenter/postnotificationname(_:object:userinfo:deliverimmediately:)
//  https://developer.apple.com/documentation/foundation/distributednotificationcenter/suspended
//
//  Distributed notifications are untrusted and may be dropped, so the notch
//  re-reads with `getState` (see `refresh()`) instead of trusting that every
//  broadcast arrived. Nothing is posted unless J-Buds is running, and the
//  earbuds' mode is only ever shown as current once J-Buds confirmed it.
//

import AppKit
import Combine
import Defaults
import Foundation
import Observation
import OSLog

extension Defaults.Keys {
    /// Off by default: nothing changes until the user opts in.
    static let jbudsIntegration = Key<Bool>("jbudsIntegration", default: false)
    static let jbudsShowHUD = Key<Bool>("jbudsShowHUD", default: true)
    /// Off by default: J-Buds shows its own connect card. Needs `jbudsShowHUD` too.
    static let jbudsShowConnection = Key<Bool>("jbudsShowConnection", default: false)
}

// MARK: - Transport

/// Posts requests to J-Buds and hands back its state messages (the JSON string
/// from the notification's `object`).
@MainActor
protocol JBudsTransport: AnyObject {
    func post(_ json: String)
    func observe(_ handler: @escaping @MainActor @Sendable (String) -> Void) -> AnyObject
    func cancel(_ token: AnyObject)
}

@MainActor
final class DistributedJBudsTransport: JBudsTransport {
    func post(_ json: String) {
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name(JBudsBridgeNames.request),
            object: json,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    func observe(_ handler: @escaping @MainActor @Sendable (String) -> Void) -> AnyObject {
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(JBudsBridgeNames.state),
            object: nil,
            queue: .main
        ) { notification in
            // Pull the payload out first; a Notification is not Sendable.
            guard let json = notification.object as? String else { return }
            MainActor.assumeIsolated { handler(json) }
        }
    }

    func cancel(_ token: AnyObject) {
        guard let token = token as? NSObjectProtocol else { return }
        DistributedNotificationCenter.default().removeObserver(token)
    }
}

// MARK: - App locator

/// Where J-Buds is: installed, running, launching, quitting.
@MainActor
protocol JBudsAppLocator: AnyObject {
    var isInstalled: Bool { get }
    var isRunning: Bool { get }
    /// `running` is true for a launch of J-Buds, false for its quit.
    func observeLaunchAndQuit(_ handler: @escaping @MainActor @Sendable (_ running: Bool) -> Void)
        -> [AnyObject]
    func cancel(_ tokens: [AnyObject])
    func open()
}

@MainActor
final class WorkspaceJBudsAppLocator: JBudsAppLocator {
    private var appURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: JBudsBridgeNames.appBundleID)
    }

    var isInstalled: Bool { appURL != nil }

    var isRunning: Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == JBudsBridgeNames.appBundleID
        }
    }

    /// J-Buds is an agent (`LSUIElement`), and NSWorkspace posts neither
    /// `didLaunchApplicationNotification` nor `didTerminateApplicationNotification`
    /// for agents; Apple's documentation for both says to use key-value
    /// observing of `runningApplications` instead. The returned token is the
    /// observation; `cancel` invalidates it.
    /// https://developer.apple.com/documentation/appkit/nsworkspace/didlaunchapplicationnotification
    func observeLaunchAndQuit(_ handler: @escaping @MainActor @Sendable (Bool) -> Void)
        -> [AnyObject]
    {
        [RunningObservation(initiallyRunning: isRunning, handler: handler)]
    }

    func cancel(_ tokens: [AnyObject]) {
        for case let token as RunningObservation in tokens { token.invalidate() }
    }

    func open() {
        guard let url = appURL else { return }
        NSWorkspace.shared.openApplication(
            at: url, configuration: NSWorkspace.OpenConfiguration()
        ) { _, error in
            if let error {
                Logger(subsystem: "theboringteam.boringnotch", category: "jbuds")
                    .error("open J-Buds failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

/// KVO on `NSWorkspace.runningApplications`, reduced to J-Buds' running state:
/// the handler fires only when that state flips.
@MainActor
private final class RunningObservation {
    private var lastRunning: Bool
    private var isInvalidated = false
    private var observation: NSKeyValueObservation?
    private let handler: @MainActor @Sendable (Bool) -> Void

    init(initiallyRunning: Bool, handler: @escaping @MainActor @Sendable (Bool) -> Void) {
        lastRunning = initiallyRunning
        self.handler = handler
        observation = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) {
            [weak self] _, _ in
            // The change may be delivered on any thread; evaluate on main.
            let observer = self
            DispatchQueue.main.async {
                MainActor.assumeIsolated { observer?.check() }
            }
        }
    }

    func invalidate() {
        isInvalidated = true
        observation?.invalidate()
        observation = nil
    }

    private func check() {
        guard !isInvalidated else { return }
        let running = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == JBudsBridgeNames.appBundleID
        }
        guard running != lastRunning else { return }
        lastRunning = running
        Logger(subsystem: "theboringteam.boringnotch", category: "jbuds")
            .notice("jbuds app running=\(running, privacy: .public)")
        handler(running)
    }
}

// MARK: - HUD events

/// What the closed-notch HUD announces: a confirmed mode change or a connection
/// change. Both are `.earbuds` sneak peeks; the value tells them apart (see
/// `JBudsHUD.connectedValue`).
enum JBudsHUDEvent: Equatable, Sendable {
    case mode(JBudsNoiseMode)
    case connection(JBudsConnectionEvent)

    var sneakValue: CGFloat {
        switch self {
        case .mode(let mode): CGFloat(mode.rawValue)
        case .connection(.connected): JBudsHUD.connectedValue
        case .connection(.disconnected): JBudsHUD.disconnectedValue
        }
    }

    var icon: String {
        switch self {
        case .mode(let mode): mode.symbolName
        case .connection: JBudsSlotPresentation.earbudsSymbol
        }
    }
}

// MARK: - Manager

@MainActor
@Observable
final class JBudsManager {
    /// The HUD is the earbuds sneak-peek event; the coordinator presents it.
    static let shared = JBudsManager(
        transport: DistributedJBudsTransport(), locator: WorkspaceJBudsAppLocator(),
        hud: { event in
            NotchUIEventBus.events.send(
                .sneakPeek(type: .earbuds, value: event.sneakValue, icon: event.icon))
        })

    enum Availability: Equatable {
        case disabled, notInstalled, notRunning, running
    }

    private static let timeoutMessage = "J-Buds did not answer"
    private static let log = Logger(subsystem: "theboringteam.boringnotch", category: "jbuds")

    private(set) var availability: Availability = .disabled
    private(set) var inbox = JBudsInbox()
    /// The mode the user asked for and J-Buds has not confirmed yet.
    private(set) var pendingTarget: JBudsNoiseMode?
    /// J-Buds' last uuid-less broadcast said a change is in flight. Display only
    /// (the slot pulses, the picker withholds its check mark); it never blocks a
    /// click, and it ends on its own after `pendingBound` if the closing
    /// `pending: false` broadcast is dropped, since a reply cannot clear it.
    private(set) var externalPending = false
    private var requestTimedOut = false

    var state: JBudsState? { inbox.state }
    var lastError: String? { inbox.lastError ?? (requestTimedOut ? Self.timeoutMessage : nil) }

    let replyTimeout: (JBudsRequest) -> TimeInterval
    /// How long after J-Buds launches the notch asks for its state, in case the
    /// ready broadcast was missed.
    let launchDelay: TimeInterval
    /// The longest `externalPending` can last without a closing broadcast.
    let pendingBound: TimeInterval
    /// The default for `connectionSettle`. J-Buds reconnects by itself, with the
    /// bridge reporting a disconnect first, in three places:
    /// - after a Mic setting change, which drops the link, then waits 2.5 s
    ///   before reconnecting;
    /// - after its Reconnect button, which waits 1 s before the first attempt;
    /// - on every Mac wake, which calls the same reconnect.
    /// Each also needs the RFCOMM handshake, so 4 s covers all three with room.
    /// The cost is that a real "Disconnected" shows about 4 s late.
    static let defaultConnectionSettle: TimeInterval = 4

    /// How long a "Disconnected" announcement is held. If the earbuds are back
    /// inside it, nothing is shown, neither "Disconnected" nor the "Connected"
    /// that would follow: the reconnect was J-Buds' own (see
    /// `defaultConnectionSettle`) or a blip. A clean J-Buds quit posts a
    /// disconnected state a moment before the notch learns the app is gone
    /// (bridge.md); the quit, and `stop()`, cancel the hold. "Connected" is
    /// announced only when no hold was pending: after a "Disconnected" that was
    /// shown, or on a first connect while J-Buds was already running with the
    /// earbuds away.
    let connectionSettle: TimeInterval
    @ObservationIgnored private let transport: JBudsTransport
    @ObservationIgnored private let locator: JBudsAppLocator
    @ObservationIgnored private let hud: @MainActor (JBudsHUDEvent) -> Void

    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var stateToken: AnyObject?
    @ObservationIgnored private var locatorTokens: [AnyObject] = []
    /// uuids of requests this app posted; replies to anything else are ignored.
    @ObservationIgnored private var ownRequestIDs: Set<String> = []
    @ObservationIgnored private var deadlines: [String: Task<Void, Never>] = [:]
    /// The mode request that set `pendingTarget`; only its timeout clears it.
    @ObservationIgnored private var pendingRequestID: String?
    @ObservationIgnored private var launchProbe: Task<Void, Never>?
    /// The launch recovery's getState: if it goes unanswered after J-Buds'
    /// broadcast already brought the notch to `.running`, that is not an error.
    @ObservationIgnored private var probeRequestID: String?
    @ObservationIgnored private var externalPendingExpiry: Task<Void, Never>?
    @ObservationIgnored private var disconnectAnnouncement: Task<Void, Never>?
    @ObservationIgnored private var settingCancellable: AnyCancellable?

    init(
        transport: JBudsTransport,
        locator: JBudsAppLocator,
        replyTimeout: @escaping (JBudsRequest) -> TimeInterval = {
            ["setNoiseMode", "setAncType", "setTransparencyType", "cycle"].contains($0.command)
                ? 12 : 6
        },
        launchDelay: TimeInterval = 1.5,
        pendingBound: TimeInterval = 15,
        connectionSettle: TimeInterval = JBudsManager.defaultConnectionSettle,
        hud: @escaping @MainActor (JBudsHUDEvent) -> Void
    ) {
        self.transport = transport
        self.locator = locator
        self.replyTimeout = replyTimeout
        self.launchDelay = launchDelay
        self.pendingBound = pendingBound
        self.connectionSettle = connectionSettle
        self.hud = hud
    }

    // MARK: Lifecycle

    /// Starts or stops from the `jbudsIntegration` setting, and from then on
    /// follows that setting. The subscription is made on the first `applySetting`,
    /// not in `init`; tests pass `enabled:` so they never read or write the
    /// user's key. `enabled` defaults to the stored setting; it is a parameter so a test can
    /// drive an injected manager without touching the user's real preference.
    func applySetting(enabled: Bool = Defaults[.jbudsIntegration]) {
        if settingCancellable == nil {
            settingCancellable = Defaults.publisher(.jbudsIntegration, options: [])
                .sink { [weak self] _ in
                    Task { @MainActor in self?.applySetting() }
                }
        }
        if enabled { start() } else { stop() }
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        // Subscribe before posting, or a fast reply can be missed.
        stateToken = transport.observe { [weak self] json in self?.handle(json) }
        locatorTokens = locator.observeLaunchAndQuit { [weak self] running in
            self?.handleLaunchOrQuit(running: running)
        }
        guard locator.isInstalled else {
            availability = .notInstalled
            return
        }
        if locator.isRunning {
            availability = .running
            send(.getState())
        } else {
            // Wait for J-Buds' ready broadcast; requests sent earlier are lost.
            availability = .notRunning
        }
    }

    func stop() {
        if let stateToken { transport.cancel(stateToken) }
        stateToken = nil
        locator.cancel(locatorTokens)
        locatorTokens = []
        isStarted = false
        forgetEverything()
        availability = .disabled
    }

    /// Re-reads the state; distributed notifications can be dropped.
    func refresh() {
        send(.getState())
    }

    // MARK: Requests

    func select(_ mode: JBudsNoiseMode) {
        guard availability == .running else { return }
        pendingTarget = mode
        send(.setNoiseMode(mode), setsPending: true)
    }

    func cycle() {
        guard availability == .running else { return }
        pendingTarget = (pendingTarget ?? state?.mode)?.next
        send(.cycle(), setsPending: true)
    }

    func setAncType(_ type: JBudsAncType) {
        send(.setAncType(type))
    }

    func setTransparencyType(_ type: JBudsTransparencyType) {
        send(.setTransparencyType(type))
    }

    func showPanel() {
        send(.showPanel())
    }

    func openJBuds() {
        locator.open()
    }

    /// Posts only while J-Buds is running, and starts the reply deadline.
    /// `probe` also allows it while `.notRunning` if the locator says J-Buds is
    /// up (the launch recovery, whose reply promotes to `.running`).
    private func send(_ request: JBudsRequest, setsPending: Bool = false, probe: Bool = false) {
        guard availability == .running || (probe && availability == .notRunning),
            let json = request.json()
        else { return }
        ownRequestIDs.insert(request.uuid)
        if setsPending { pendingRequestID = request.uuid }
        let timeout = replyTimeout(request)
        let uuid = request.uuid
        deadlines[uuid] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            self?.expire(uuid)
        }
        Self.log.notice(
            "request posted command=\(request.command, privacy: .public) uuid=\(uuid, privacy: .public)"
        )
        transport.post(json)
    }

    /// No reply in time. The uuid leaves the ledger, so a late reply is dropped
    /// like any foreign one. Only the request that set `pendingTarget` clears it.
    private func expire(_ uuid: String) {
        guard deadlines.removeValue(forKey: uuid) != nil else { return }
        ownRequestIDs.remove(uuid)
        if availability == .running && uuid != probeRequestID { requestTimedOut = true }
        if uuid == pendingRequestID {
            pendingTarget = nil
            pendingRequestID = nil
        }
    }

    // MARK: Incoming

    private func handle(_ json: String) {
        guard availability != .disabled, let message = JBudsStateMessage.parse(json) else { return }
        // A disconnected broadcast that trails J-Buds' quit must not bring the
        // notch back to `.running`. A connected one always can (J-Buds is up).
        if availability == .notRunning, !message.state.connected, !locator.isRunning {
            Self.log.notice("state dropped after quit")
            return
        }
        let ours = message.uuid.map(ownRequestIDs.contains) ?? false
        Self.log.notice(
            "state received uuid=\(message.uuid ?? "broadcast", privacy: .public) mode=\(message.state.noiseMode.map(String.init) ?? "nil", privacy: .public) pending=\(message.pending, privacy: .public) ours=\(ours, privacy: .public)"
        )

        guard
            case .updated(let announce, let connection) = inbox.accept(
                message, ownRequestIDs: ownRequestIDs)
        else { return }

        if let uuid = message.uuid {
            ownRequestIDs.remove(uuid)
            deadlines.removeValue(forKey: uuid)?.cancel()
        }
        availability = .running
        // A reply, or a broadcast that is no longer pending, settles the request.
        if message.uuid != nil || !inbox.pending { requestTimedOut = false }
        if message.uuid == nil { setExternalPending(message.pending) }
        // Only a closing broadcast or the reply to the mode request settles the
        // notch's own pending change; any other reply may predate J-Buds' first
        // pending broadcast.
        if (message.uuid == nil && !inbox.pending) || message.uuid == pendingRequestID {
            pendingTarget = nil
            pendingRequestID = nil
        }
        // One announcement per message; the inbox already made them exclusive.
        if let connection {
            announceConnection(connection)
        } else if let mode = announce, Defaults[.jbudsShowHUD] {
            hud(.mode(mode))
        }
    }

    /// Connect/disconnect HUDs need both the master HUD switch and their own.
    private var showsConnectionHUD: Bool {
        Defaults[.jbudsShowHUD] && Defaults[.jbudsShowConnection]
    }

    private func announceConnection(_ connection: JBudsConnectionEvent) {
        let hadPendingDisconnect = disconnectAnnouncement != nil
        disconnectAnnouncement?.cancel()
        disconnectAnnouncement = nil
        switch connection {
        case .connected:
            // A reconnect inside the hold cancelled a disconnect nobody saw, so
            // there is nothing to undo: show nothing.
            guard !hadPendingDisconnect, showsConnectionHUD else { return }
            hud(.connection(.connected))
        case .disconnected:
            let settle = connectionSettle
            disconnectAnnouncement = Task { [weak self] in
                try? await Task.sleep(for: .seconds(settle))
                guard !Task.isCancelled, let self else { return }
                self.disconnectAnnouncement = nil
                // Still the case after the wait: J-Buds up and the earbuds away.
                guard self.availability == .running, self.state?.connected == false,
                    self.showsConnectionHUD
                else { return }
                self.hud(.connection(.disconnected))
            }
        }
    }

    private func setExternalPending(_ pending: Bool) {
        externalPendingExpiry?.cancel()
        externalPendingExpiry = nil
        externalPending = pending
        guard pending else { return }
        let bound = pendingBound
        externalPendingExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(bound))
            guard !Task.isCancelled else { return }
            self?.externalPending = false
        }
    }

    private func handleLaunchOrQuit(running: Bool) {
        if running {
            // Not ready yet: wait for the ready broadcast. If it was missed (or
            // dropped by the quit guard), one delayed getState recovers.
            if availability == .notInstalled { availability = .notRunning }
            scheduleLaunchProbe()
        } else {
            forgetEverything()
            availability = .notRunning
        }
    }

    private func scheduleLaunchProbe() {
        launchProbe?.cancel()
        let delay = launchDelay
        launchProbe = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.isStarted, self.locator.isRunning else {
                return
            }
            let request = JBudsRequest.getState()
            self.probeRequestID = request.uuid
            self.send(request, probe: true)
        }
    }

    private func forgetEverything() {
        launchProbe?.cancel()
        launchProbe = nil
        probeRequestID = nil
        externalPendingExpiry?.cancel()
        externalPendingExpiry = nil
        disconnectAnnouncement?.cancel()
        disconnectAnnouncement = nil
        externalPending = false
        pendingRequestID = nil
        deadlines.values.forEach { $0.cancel() }
        deadlines = [:]
        ownRequestIDs = []
        inbox.reset()
        pendingTarget = nil
        requestTimedOut = false
    }
}
