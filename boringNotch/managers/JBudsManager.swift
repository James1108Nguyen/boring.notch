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

    func observeLaunchAndQuit(_ handler: @escaping @MainActor @Sendable (Bool) -> Void)
        -> [AnyObject]
    {
        let center = NSWorkspace.shared.notificationCenter
        func observer(_ name: Notification.Name, running: Bool) -> NSObjectProtocol {
            center.addObserver(forName: name, object: nil, queue: .main) { notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication
                guard app?.bundleIdentifier == JBudsBridgeNames.appBundleID else { return }
                MainActor.assumeIsolated { handler(running) }
            }
        }
        return [
            observer(NSWorkspace.didLaunchApplicationNotification, running: true),
            observer(NSWorkspace.didTerminateApplicationNotification, running: false),
        ]
    }

    func cancel(_ tokens: [AnyObject]) {
        let center = NSWorkspace.shared.notificationCenter
        for case let token as NSObjectProtocol in tokens { center.removeObserver(token) }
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

// MARK: - Manager

@MainActor
@Observable
final class JBudsManager {
    /// Task 5 replaces the no-op HUD with the earbuds sneak-peek event.
    static let shared = JBudsManager(
        transport: DistributedJBudsTransport(), locator: WorkspaceJBudsAppLocator(),
        hud: { _ in })

    enum Availability: Equatable {
        case disabled, notInstalled, notRunning, running
    }

    private static let timeoutMessage = "J-Buds did not answer"
    private static let log = Logger(subsystem: "theboringteam.boringnotch", category: "jbuds")

    private(set) var availability: Availability = .disabled
    private(set) var inbox = JBudsInbox()
    /// The mode the user asked for and J-Buds has not confirmed yet.
    private(set) var pendingTarget: JBudsNoiseMode?
    private var requestTimedOut = false

    var state: JBudsState? { inbox.state }
    var lastError: String? { inbox.lastError ?? (requestTimedOut ? Self.timeoutMessage : nil) }

    let replyTimeout: (JBudsRequest) -> TimeInterval
    @ObservationIgnored private let transport: JBudsTransport
    @ObservationIgnored private let locator: JBudsAppLocator
    @ObservationIgnored private let hud: @MainActor (JBudsNoiseMode) -> Void

    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var stateToken: AnyObject?
    @ObservationIgnored private var locatorTokens: [AnyObject] = []
    /// uuids of requests this app posted; replies to anything else are ignored.
    @ObservationIgnored private var ownRequestIDs: Set<String> = []
    @ObservationIgnored private var deadlines: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var settingCancellable: AnyCancellable?

    init(
        transport: JBudsTransport,
        locator: JBudsAppLocator,
        replyTimeout: @escaping (JBudsRequest) -> TimeInterval = {
            ["setNoiseMode", "setAncType", "setTransparencyType", "cycle"].contains($0.command)
                ? 12 : 6
        },
        hud: @escaping @MainActor (JBudsNoiseMode) -> Void
    ) {
        self.transport = transport
        self.locator = locator
        self.replyTimeout = replyTimeout
        self.hud = hud
    }

    // MARK: Lifecycle

    /// Starts or stops from the `jbudsIntegration` setting, and from then on
    /// follows that setting. The subscription is made here, not in `init`, so a
    /// manager that was never applied (a test's) never reacts to the setting.
    func applySetting() {
        if settingCancellable == nil {
            settingCancellable = Defaults.publisher(.jbudsIntegration, options: [])
                .sink { [weak self] _ in
                    Task { @MainActor in self?.applySetting() }
                }
        }
        if Defaults[.jbudsIntegration] { start() } else { stop() }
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
        send(.setNoiseMode(mode))
    }

    func cycle() {
        guard availability == .running else { return }
        pendingTarget = (pendingTarget ?? state?.mode)?.next
        send(.cycle())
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
    private func send(_ request: JBudsRequest) {
        guard availability == .running, let json = request.json() else { return }
        requestTimedOut = false
        ownRequestIDs.insert(request.uuid)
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

    /// No reply in time. The uuid stays ours, so a late reply is still applied.
    private func expire(_ uuid: String) {
        guard deadlines.removeValue(forKey: uuid) != nil else { return }
        requestTimedOut = true
        pendingTarget = nil
    }

    // MARK: Incoming

    private func handle(_ json: String) {
        guard availability != .disabled, let message = JBudsStateMessage.parse(json) else { return }
        let ours = message.uuid.map(ownRequestIDs.contains) ?? false
        Self.log.notice(
            "state received uuid=\(message.uuid ?? "broadcast", privacy: .public) mode=\(message.state.noiseMode.map(String.init) ?? "nil", privacy: .public) pending=\(message.pending, privacy: .public) ours=\(ours, privacy: .public)"
        )

        guard case .updated(let announce) = inbox.accept(message, ownRequestIDs: ownRequestIDs)
        else { return }

        if let uuid = message.uuid {
            ownRequestIDs.remove(uuid)
            deadlines.removeValue(forKey: uuid)?.cancel()
        }
        requestTimedOut = false
        availability = .running
        // A reply, or a broadcast that is no longer pending, settles the request.
        if !inbox.pending { pendingTarget = nil }
        if let mode = announce, Defaults[.jbudsShowHUD] { hud(mode) }
    }

    private func handleLaunchOrQuit(running: Bool) {
        if running {
            // Not ready yet: wait for the ready broadcast before posting.
            if availability == .notInstalled { availability = .notRunning }
        } else {
            forgetEverything()
            availability = .notRunning
        }
    }

    private func forgetEverything() {
        deadlines.values.forEach { $0.cancel() }
        deadlines = [:]
        ownRequestIDs = []
        inbox.reset()
        pendingTarget = nil
        requestTimedOut = false
    }
}
