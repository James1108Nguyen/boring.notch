//
//  JSpaceManager.swift
//  boringNotch
//
//  Follows the JSpace app (the user's own system monitor) over its
//  DistributedNotificationCenter bridge: holds the subscription lease, folds
//  the state broadcasts into what the notch shows, turns events into the
//  `.systemAlert` sneak peek, and sends the System tab's actions.
//
//  JBudsManager is the model: the same sandbox rules (JSON in `object`,
//  `userInfo: nil`, `deliverImmediately: true`, observing explicit names
//  only), the transport and app locator behind protocols so the logic is
//  testable without the real notification center, and events out to the
//  notch only through an injected closure.
//
//  JSpace publishes nothing unless a client holds a lease, so this manager
//  sends `subscribe` on start and every `leaseInterval` while JSpace runs,
//  and `unsubscribe` when the integration is switched off or the app quits.
//  No state for `JSpaceInbox.defaultStaleAfter` seconds means disconnected.
//

import AppKit
import Combine
import Defaults
import Foundation
import Observation
import OSLog
import SwiftUI

/// The numbers a stats surface shows.
struct JSpaceMetrics: Codable, Hashable, Sendable, Defaults.Serializable {
    var network = true
    var ram = true
    var disk = true
    var cpu = false
    var gpu = false
    /// Charger in / battery ± watts.
    var power = false

    init(network: Bool = true, ram: Bool = true, disk: Bool = true, cpu: Bool = false,
         gpu: Bool = false, power: Bool = false) {
        self.network = network
        self.ram = ram
        self.disk = disk
        self.cpu = cpu
        self.gpu = gpu
        self.power = power
    }

    /// Keys added later decode to their defaults, so a saved choice survives.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = JSpaceMetrics()
        network = try c.decodeIfPresent(Bool.self, forKey: .network) ?? d.network
        ram = try c.decodeIfPresent(Bool.self, forKey: .ram) ?? d.ram
        disk = try c.decodeIfPresent(Bool.self, forKey: .disk) ?? d.disk
        cpu = try c.decodeIfPresent(Bool.self, forKey: .cpu) ?? d.cpu
        gpu = try c.decodeIfPresent(Bool.self, forKey: .gpu) ?? d.gpu
        power = try c.decodeIfPresent(Bool.self, forKey: .power) ?? d.power
    }

    var isEmpty: Bool { !(network || ram || disk || cpu || gpu || power) }
}

/// Which JSpace alerts may peek on the notch. Dev-port start/stop is off by
/// default: long-running services (postgres, redis…) make it noisy.
struct JSpaceAlertKinds: Codable, Hashable, Sendable, Defaults.Serializable {
    var ramPressure = true
    var diskLow = true
    var devPorts = false
    var speedtest = true

    /// Unknown (future) kinds are allowed; the master switch still applies.
    func allows(_ kind: String) -> Bool {
        switch kind {
        case "ramPressure": ramPressure
        case "diskLow": diskLow
        case "devPortStarted", "devPortStopped": devPorts
        case "speedtestDone": speedtest
        default: true
        }
    }
}

extension Defaults.Keys {
    /// Off by default: nothing is sent to JSpace until the user opts in.
    static let jspaceIntegration = Key<Bool>("jspaceIntegration", default: false)
    /// Network ↑/↓ on the left of the closed notch, RAM pressure and free disk
    /// on the right.
    static let jspaceShowIndicators = Key<Bool>("jspaceShowIndicators", default: true)
    /// The same numbers in the open notch's header, beside the gear / battery.
    static let jspaceShowInHeader = Key<Bool>("jspaceShowInHeader", default: true)
    /// Which numbers each surface shows. CPU is off by default: network, RAM
    /// pressure and free disk are what the menu bar used to show.
    static let jspaceClosedMetrics = Key<JSpaceMetrics>("jspaceClosedMetrics", default: JSpaceMetrics())
    static let jspaceOpenMetrics = Key<JSpaceMetrics>("jspaceOpenMetrics", default: JSpaceMetrics())
    /// The "System" tab of the open notch.
    static let jspaceShowTab = Key<Bool>("jspaceShowTab", default: true)
    /// JSpace's events as a sneak peek on the closed notch.
    static let jspaceShowAlerts = Key<Bool>("jspaceShowAlerts", default: true)
    static let jspaceAlertKinds = Key<JSpaceAlertKinds>("jspaceAlertKinds", default: JSpaceAlertKinds())
    /// Kill buttons and quick actions in the System tab; off makes it read-only.
    static let jspaceAllowActions = Key<Bool>("jspaceAllowActions", default: true)
}

// MARK: - Transport

/// Posts requests to JSpace and hands back the JSON strings of its state and
/// event notifications.
@MainActor
protocol JSpaceTransport: AnyObject {
    func post(_ json: String)
    /// `name` is `JSpaceBridgeNames.state` or `.event`.
    func observe(_ name: String, _ handler: @escaping @MainActor @Sendable (String) -> Void)
        -> AnyObject
    func cancel(_ token: AnyObject)
}

@MainActor
final class DistributedJSpaceTransport: JSpaceTransport {
    func post(_ json: String) {
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name(JSpaceBridgeNames.request),
            object: json,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    func observe(_ name: String, _ handler: @escaping @MainActor @Sendable (String) -> Void)
        -> AnyObject
    {
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(name),
            object: nil,
            queue: .main
        ) { notification in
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

@MainActor
protocol JSpaceAppLocator: AnyObject {
    var isInstalled: Bool { get }
    var isRunning: Bool { get }
    /// `running` is true for a launch of JSpace, false for its quit.
    func observeLaunchAndQuit(_ handler: @escaping @MainActor @Sendable (_ running: Bool) -> Void)
        -> [AnyObject]
    func cancel(_ tokens: [AnyObject])
    func open()
}

@MainActor
final class WorkspaceJSpaceAppLocator: JSpaceAppLocator {
    private var appURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: JSpaceBridgeNames.appBundleID)
    }

    var isInstalled: Bool { appURL != nil }

    var isRunning: Bool { Self.jspaceRunning() }

    nonisolated static func jspaceRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == JSpaceBridgeNames.appBundleID
        }
    }

    /// KVO on `runningApplications` (works for regular and agent apps alike,
    /// so this does not depend on how JSpace sets `LSUIElement`).
    func observeLaunchAndQuit(_ handler: @escaping @MainActor @Sendable (Bool) -> Void)
        -> [AnyObject]
    {
        [JSpaceRunningObservation(initiallyRunning: isRunning, handler: handler)]
    }

    func cancel(_ tokens: [AnyObject]) {
        for case let token as JSpaceRunningObservation in tokens { token.invalidate() }
    }

    func open() {
        guard let url = appURL else { return }
        NSWorkspace.shared.openApplication(
            at: url, configuration: NSWorkspace.OpenConfiguration()
        ) { _, error in
            if let error {
                Logger(subsystem: "theboringteam.boringnotch", category: "jspace")
                    .error("open JSpace failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

/// KVO on `NSWorkspace.runningApplications`, reduced to JSpace's running
/// state: the handler fires only when that state flips. A copy of the J-Buds
/// one with JSpace's bundle id.
@MainActor
private final class JSpaceRunningObservation {
    private var lastRunning: Bool
    private var isInvalidated = false
    private var observation: NSKeyValueObservation?
    private let handler: @MainActor @Sendable (Bool) -> Void

    init(initiallyRunning: Bool, handler: @escaping @MainActor @Sendable (Bool) -> Void) {
        lastRunning = initiallyRunning
        self.handler = handler
        observation = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) {
            [weak self] _, _ in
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
        let running = WorkspaceJSpaceAppLocator.jspaceRunning()
        guard running != lastRunning else { return }
        lastRunning = running
        Logger(subsystem: "theboringteam.boringnotch", category: "jspace")
            .notice("jspace app running=\(running, privacy: .public)")
        handler(running)
    }
}

// MARK: - Manager

@MainActor
@Observable
final class JSpaceManager {
    /// Alerts become the `.systemAlert` sneak peek; the coordinator presents it.
    static let shared = JSpaceManager(
        transport: DistributedJSpaceTransport(), locator: WorkspaceJSpaceAppLocator(),
        alert: { event in
            NotchUIEventBus.events.send(
                .sneakPeek(
                    type: .systemAlert, value: JSpaceAlertHUD.value(for: event.severity),
                    icon: JSpaceAlertHUD.symbol(for: event),
                    accent: JSpaceAlertHUD.color(for: event.severity),
                    duration: JSpaceAlertHUD.duration))
        })

    enum Availability: Equatable {
        case disabled, notInstalled, notRunning, running
    }

    private static let log = Logger(subsystem: "theboringteam.boringnotch", category: "jspace")
    static let timeoutText = "JSpace không phản hồi"

    private(set) var availability: Availability = .disabled
    private(set) var inbox: JSpaceInbox
    /// JSpace runs and its last state is fresh. Everything that shows numbers
    /// (indicators, the System tab) keys off this.
    private(set) var isConnected = false
    /// The result line of the System tab's last action.
    private(set) var actionStatus: JSpaceActionStatus?
    /// The event the `.systemAlert` sneak peek is showing.
    private(set) var currentAlert: JSpaceEventMessage?

    /// The live state, only while connected.
    var state: JSpaceState? { isConnected ? inbox.state : nil }

    let leaseInterval: TimeInterval
    let launchDelay: TimeInterval
    let replyTimeout: TimeInterval
    /// How long a finished action's result stays on screen.
    let statusLinger: TimeInterval

    @ObservationIgnored private let transport: JSpaceTransport
    @ObservationIgnored private let locator: JSpaceAppLocator
    @ObservationIgnored private let alert: @MainActor (JSpaceEventMessage) -> Void
    @ObservationIgnored private let alertsEnabled: @MainActor (String) -> Bool
    @ObservationIgnored private let clock: () -> Date

    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var observerTokens: [AnyObject] = []
    @ObservationIgnored private var locatorTokens: [AnyObject] = []
    @ObservationIgnored private var leaseTask: Task<Void, Never>?
    @ObservationIgnored private var staleTask: Task<Void, Never>?
    @ObservationIgnored private var statusClearTask: Task<Void, Never>?
    /// Only action requests are tracked; subscribe replies are plain state.
    @ObservationIgnored private var pendingActions: [String: JSpaceAction] = [:]
    @ObservationIgnored private var deadlines: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var settingCancellable: AnyCancellable?

    init(
        transport: JSpaceTransport,
        locator: JSpaceAppLocator,
        leaseInterval: TimeInterval = 10,
        launchDelay: TimeInterval = 1.5,
        replyTimeout: TimeInterval = 8,
        statusLinger: TimeInterval = 4,
        staleAfter: TimeInterval = JSpaceInbox.defaultStaleAfter,
        clock: @escaping () -> Date = Date.init,
        alertsEnabled: @escaping @MainActor (String) -> Bool = { kind in
            Defaults[.jspaceShowAlerts] && Defaults[.jspaceAlertKinds].allows(kind)
        },
        alert: @escaping @MainActor (JSpaceEventMessage) -> Void
    ) {
        self.transport = transport
        self.locator = locator
        self.leaseInterval = leaseInterval
        self.launchDelay = launchDelay
        self.replyTimeout = replyTimeout
        self.statusLinger = statusLinger
        self.inbox = JSpaceInbox(staleAfter: staleAfter)
        self.clock = clock
        self.alertsEnabled = alertsEnabled
        self.alert = alert
    }

    // MARK: Lifecycle

    /// Starts or stops from the `jspaceIntegration` setting and from then on
    /// follows it. Tests pass `enabled:` so they never read the user's key.
    func applySetting(enabled: Bool = Defaults[.jspaceIntegration]) {
        if settingCancellable == nil {
            settingCancellable = Defaults.publisher(.jspaceIntegration, options: [])
                .sink { [weak self] _ in
                    Task { @MainActor in self?.applySetting() }
                }
        }
        if enabled { start() } else { stop() }
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        // Observe before subscribing, or the first state can be missed.
        observerTokens = [
            transport.observe(JSpaceBridgeNames.state) { [weak self] json in
                self?.handleState(json)
            },
            transport.observe(JSpaceBridgeNames.event) { [weak self] json in
                self?.handleEvent(json)
            },
        ]
        locatorTokens = locator.observeLaunchAndQuit { [weak self] running in
            self?.handleLaunchOrQuit(running: running)
        }
        if locator.isRunning {
            availability = .running
            startLease(after: 0)
        } else {
            availability = locator.isInstalled ? .notRunning : .notInstalled
        }
    }

    /// Ends the lease at once (so JSpace restores its menu-bar items) and
    /// forgets everything. Also called from `applicationWillTerminate`.
    func stop() {
        if isStarted, availability == .running, let json = JSpaceRequest.unsubscribe().json() {
            Self.log.notice("unsubscribe")
            transport.post(json)
        }
        observerTokens.forEach(transport.cancel)
        observerTokens = []
        locator.cancel(locatorTokens)
        locatorTokens = []
        isStarted = false
        forgetEverything()
        availability = .disabled
    }

    func openJSpace() {
        locator.open()
    }

    // MARK: Lease

    private func startLease(after delay: TimeInterval) {
        leaseTask?.cancel()
        let interval = leaseInterval
        leaseTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            while !Task.isCancelled {
                guard let self, self.isStarted, self.availability == .running else { return }
                self.post(.subscribe())
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func post(_ request: JSpaceRequest) {
        guard let json = request.json() else { return }
        transport.post(json)
    }

    // MARK: Actions

    /// Sends an action. The caller has already asked for confirmation.
    func perform(_ action: JSpaceAction) {
        guard availability == .running else { return }
        let request = action.request()
        let uuid = request.uuid
        pendingActions[uuid] = action
        setStatus(.init(phase: .pending, text: action.pendingText), linger: false)
        let timeout = replyTimeout
        deadlines[uuid] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            self?.expire(uuid)
        }
        Self.log.notice(
            "request posted command=\(request.command, privacy: .public) uuid=\(uuid, privacy: .public)"
        )
        post(request)
    }

    private func expire(_ uuid: String) {
        guard deadlines.removeValue(forKey: uuid) != nil else { return }
        pendingActions.removeValue(forKey: uuid)
        setStatus(.init(phase: .failed, text: Self.timeoutText), linger: true)
    }

    private func settle(_ uuid: String, error: String?) {
        deadlines.removeValue(forKey: uuid)?.cancel()
        guard let action = pendingActions.removeValue(forKey: uuid) else { return }
        if let error {
            setStatus(.init(phase: .failed, text: error), linger: true)
        } else {
            // An `actionDone` event, if one follows, replaces this text.
            setStatus(.init(phase: .succeeded, text: action.successText), linger: true)
        }
    }

    private func setStatus(_ status: JSpaceActionStatus?, linger: Bool) {
        statusClearTask?.cancel()
        statusClearTask = nil
        actionStatus = status
        guard linger, status != nil else { return }
        let delay = statusLinger
        statusClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.actionStatus = nil
        }
    }

    // MARK: Incoming

    private func handleState(_ json: String) {
        guard availability != .disabled, let message = JSpaceStateMessage.parse(json) else {
            return
        }
        // A trailing broadcast after JSpace quit must not bring it back.
        if availability != .running {
            guard locator.isRunning else { return }
            availability = .running
            startLease(after: 0)
        }
        let outcome = inbox.accept(
            message, ownRequestIDs: Set(pendingActions.keys), now: clock())
        if case .reply(let uuid, let error) = outcome {
            settle(uuid, error: error)
        }
        if message.state != nil {
            isConnected = true
            scheduleStaleCheck()
        }
    }

    private func handleEvent(_ json: String) {
        guard availability == .running, let event = JSpaceEventMessage.parse(json) else { return }
        if event.isActionDone {
            // The System tab's result line already says it; no sneak peek.
            let text = [event.title, event.detail].compactMap { $0 }
                .filter { !$0.isEmpty }.joined(separator: " · ")
            let failed = event.severity != .info
            setStatus(.init(phase: failed ? .failed : .succeeded, text: text), linger: true)
            return
        }
        guard alertsEnabled(event.kind) else { return }
        currentAlert = event
        alert(event)
    }

    /// Flips `isConnected` off when no state followed within `staleAfter`.
    private func scheduleStaleCheck() {
        staleTask?.cancel()
        let wait = inbox.staleAfter
        staleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            if !self.inbox.isFresh(now: self.clock()) {
                Self.log.notice("state stale; disconnected")
                self.isConnected = false
            }
        }
    }

    private func handleLaunchOrQuit(running: Bool) {
        if running {
            availability = .running
            // Give JSpace a moment to set up its observer; the lease loop
            // repeats anyway, so a lost first subscribe costs one interval.
            startLease(after: launchDelay)
        } else {
            forgetEverything()
            availability = locator.isInstalled ? .notRunning : .notInstalled
        }
    }

    private func forgetEverything() {
        leaseTask?.cancel()
        leaseTask = nil
        staleTask?.cancel()
        staleTask = nil
        statusClearTask?.cancel()
        statusClearTask = nil
        deadlines.values.forEach { $0.cancel() }
        deadlines = [:]
        pendingActions = [:]
        inbox.reset()
        isConnected = false
        actionStatus = nil
        currentAlert = nil
    }
}
