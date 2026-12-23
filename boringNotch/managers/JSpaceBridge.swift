//
//  JSpaceBridge.swift
//  boringNotch
//
//  Message types for the JSpace bridge. JSpace (Disk & System Manager Pro) is
//  the user's own system-monitor app; it owns all telemetry and every
//  privileged action, and exposes them to other apps through three
//  DistributedNotificationCenter names carrying a JSON string in the
//  notification's `object`.
//
//  Like JBudsBridge.swift these types are a copy of the wire format, not an
//  import: every numeric field is optional and unknown keys are ignored, so a
//  newer JSpace never breaks decoding.
//
//  The wire format (v1) is documented in JSpace's docs/notch-bridge.md.
//

import Foundation

enum JSpaceBridgeNames {
    static let request = "com.jamesnguyen.JSpace.request"
    static let state = "com.jamesnguyen.JSpace.state"
    static let event = "com.jamesnguyen.JSpace.event"
    static let appBundleID = "com.jamesnguyen.DiskManagementApp"
    /// The free-text `client` parameter of subscribe/unsubscribe.
    static let clientName = "boring.notch"
}

// MARK: - State

struct JSpaceProcess: Decodable, Equatable, Sendable, Identifiable {
    var pid: Int
    var name: String?
    var cpu: Double?
    var ramMB: Double?
    var isProtected: Bool?

    var id: Int { pid }

    /// JSpace refuses these anyway (`error: "protected"`); the notch does not
    /// even offer the button.
    var canKill: Bool { pid > 1 && isProtected != true }

    enum CodingKeys: String, CodingKey {
        case pid, name, cpu, ramMB
        case isProtected = "protected"
    }
}

struct JSpaceDevPort: Decodable, Equatable, Sendable, Identifiable {
    var port: Int
    var pid: Int
    var process: String?

    var id: String { "\(port)-\(pid)" }
    var canKill: Bool { pid > 1 }
}

/// Charger / battery flow in watts (JSpace's `state.power`).
struct JSpacePower: Decodable, Equatable, Sendable {
    var external: Bool
    var charging: Bool
    var fullyCharged: Bool
    var batteryPercent: Int?
    var adapterRatedW: Double?
    var adapterName: String?
    /// Drawn from the charger.
    var inW: Double?
    /// Used by the Mac.
    var loadW: Double?
    /// + into the battery, − out of it.
    var batteryW: Double

    init(
        external: Bool = true, charging: Bool = false, fullyCharged: Bool = false,
        batteryPercent: Int? = nil, adapterRatedW: Double? = nil, adapterName: String? = nil,
        inW: Double? = nil, loadW: Double? = nil, batteryW: Double = 0
    ) {
        self.external = external
        self.charging = charging
        self.fullyCharged = fullyCharged
        self.batteryPercent = batteryPercent
        self.adapterRatedW = adapterRatedW
        self.adapterName = adapterName
        self.inW = inW
        self.loadW = loadW
        self.batteryW = batteryW
    }

    enum CodingKeys: String, CodingKey {
        case external, charging, fullyCharged, batteryPercent, adapterRatedW, adapterName
        case inW, loadW, batteryW
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func num(_ key: CodingKeys) -> Double? { try? c.decodeIfPresent(Double.self, forKey: key) }
        func flag(_ key: CodingKeys) -> Bool { ((try? c.decodeIfPresent(Bool.self, forKey: key)) ?? nil) ?? false }
        external = flag(.external)
        charging = flag(.charging)
        fullyCharged = flag(.fullyCharged)
        batteryPercent = (try? c.decodeIfPresent(Int.self, forKey: .batteryPercent)) ?? nil
        adapterRatedW = num(.adapterRatedW)
        adapterName = (try? c.decodeIfPresent(String.self, forKey: .adapterName)) ?? nil
        inW = num(.inW)
        loadW = num(.loadW)
        batteryW = num(.batteryW) ?? 0
    }

    /// Charger power reaching neither the Mac nor the battery, ≥ 0.
    var lossW: Double? {
        guard external, let inW, let loadW else { return nil }
        return max(0, inW - loadW - max(0, batteryW))
    }

    /// The headline number: what the charger gives, or what the Mac uses on battery.
    var mainW: Double? { external ? inW : loadW }
}

struct JSpaceState: Decodable, Equatable, Sendable {
    var cpu: Double?
    var gpu: Double?
    var ramUsedGB: Double?
    var ramTotalGB: Double?
    var ramPressure: Double?
    var swapUsedGB: Double?
    var cachedFilesGB: Double?
    var diskFreeGB: Double?
    var diskTotalGB: Double?
    var netUpBps: Double?
    var netDownBps: Double?
    var cpuTempC: Double?
    var thermal: String?
    var refreshInterval: Double?
    var topProcesses: [JSpaceProcess]
    var devPorts: [JSpaceDevPort]
    var power: JSpacePower?

    init(
        cpu: Double? = nil, gpu: Double? = nil, ramUsedGB: Double? = nil,
        ramTotalGB: Double? = nil, ramPressure: Double? = nil, swapUsedGB: Double? = nil,
        cachedFilesGB: Double? = nil, diskFreeGB: Double? = nil, diskTotalGB: Double? = nil,
        netUpBps: Double? = nil, netDownBps: Double? = nil, cpuTempC: Double? = nil,
        thermal: String? = nil, refreshInterval: Double? = nil,
        topProcesses: [JSpaceProcess] = [], devPorts: [JSpaceDevPort] = [],
        power: JSpacePower? = nil
    ) {
        self.cpu = cpu
        self.gpu = gpu
        self.ramUsedGB = ramUsedGB
        self.ramTotalGB = ramTotalGB
        self.ramPressure = ramPressure
        self.swapUsedGB = swapUsedGB
        self.cachedFilesGB = cachedFilesGB
        self.diskFreeGB = diskFreeGB
        self.diskTotalGB = diskTotalGB
        self.netUpBps = netUpBps
        self.netDownBps = netDownBps
        self.cpuTempC = cpuTempC
        self.thermal = thermal
        self.refreshInterval = refreshInterval
        self.topProcesses = topProcesses
        self.devPorts = devPorts
        self.power = power
    }

    enum CodingKeys: String, CodingKey {
        case cpu, gpu, ramUsedGB, ramTotalGB, ramPressure, swapUsedGB, cachedFilesGB
        case diskFreeGB, diskTotalGB, netUpBps, netDownBps, cpuTempC, thermal
        case refreshInterval, topProcesses, devPorts, power
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A field of the wrong type is treated as missing rather than failing
        // the whole message.
        func num(_ key: CodingKeys) -> Double? { try? c.decodeIfPresent(Double.self, forKey: key) }
        cpu = num(.cpu)
        gpu = num(.gpu)
        ramUsedGB = num(.ramUsedGB)
        ramTotalGB = num(.ramTotalGB)
        ramPressure = num(.ramPressure)
        swapUsedGB = num(.swapUsedGB)
        cachedFilesGB = num(.cachedFilesGB)
        diskFreeGB = num(.diskFreeGB)
        diskTotalGB = num(.diskTotalGB)
        netUpBps = num(.netUpBps)
        netDownBps = num(.netDownBps)
        cpuTempC = num(.cpuTempC)
        thermal = try? c.decodeIfPresent(String.self, forKey: .thermal)
        refreshInterval = num(.refreshInterval)
        // One malformed entry drops only itself.
        topProcesses =
            ((try? c.decodeIfPresent([Lenient<JSpaceProcess>].self, forKey: .topProcesses)) ?? nil)?
            .compactMap(\.value) ?? []
        devPorts =
            ((try? c.decodeIfPresent([Lenient<JSpaceDevPort>].self, forKey: .devPorts)) ?? nil)?
            .compactMap(\.value) ?? []
        power = (try? c.decodeIfPresent(JSpacePower.self, forKey: .power)) ?? nil
    }

    /// RAM used as a fraction of total (0…1), nil when either is unknown.
    var ramUsedFraction: Double? {
        guard let used = ramUsedGB, let total = ramTotalGB, total > 0 else { return nil }
        return min(max(used / total, 0), 1)
    }

    /// Disk used as a fraction of total (0…1), nil when either is unknown.
    var diskUsedFraction: Double? {
        guard let free = diskFreeGB, let total = diskTotalGB, total > 0 else { return nil }
        return min(max((total - free) / total, 0), 1)
    }
}

/// Decodes a value or nothing, so one bad array element is skipped.
private struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

struct JSpaceStateMessage: Decodable, Equatable, Sendable {
    var v: Int
    var uuid: String?
    var error: String?
    var errorMessage: String?
    /// Optional so an error reply without a state still reports its error.
    var state: JSpaceState?

    /// Returns nil for invalid JSON, a message of another shape, or `v != 1`.
    static func parse(_ text: String) -> JSpaceStateMessage? {
        guard let data = text.data(using: .utf8),
            let message = try? JSONDecoder().decode(JSpaceStateMessage.self, from: data),
            message.v == 1
        else { return nil }
        return message
    }
}

// MARK: - Events

enum JSpaceSeverity: String, Sendable, Equatable {
    case info, warning, critical
}

struct JSpaceEventMessage: Decodable, Equatable, Sendable {
    var v: Int
    var kind: String
    var severityRaw: String?
    var title: String
    var detail: String?

    /// An unknown severity reads as `info`.
    var severity: JSpaceSeverity { severityRaw.flatMap(JSpaceSeverity.init(rawValue:)) ?? .info }

    var isActionDone: Bool { kind == "actionDone" }

    enum CodingKeys: String, CodingKey {
        case v, kind, title, detail
        case severityRaw = "severity"
    }

    init(v: Int = 1, kind: String, severity: String?, title: String, detail: String?) {
        self.v = v
        self.kind = kind
        self.severityRaw = severity
        self.title = title
        self.detail = detail
    }

    /// Returns nil for invalid JSON, a message without kind/title, or `v != 1`.
    static func parse(_ text: String) -> JSpaceEventMessage? {
        guard let data = text.data(using: .utf8),
            let message = try? JSONDecoder().decode(JSpaceEventMessage.self, from: data),
            message.v == 1
        else { return nil }
        return message
    }
}

// MARK: - Requests

enum JSpacePopoverTab: String, Sendable {
    case system, network, settings
}

struct JSpaceRequest: Encodable, Equatable, Sendable {
    var v = 1
    var uuid: String
    var command: String
    var parameters: [String: String]

    static func subscribe(uuid: String = UUID().uuidString) -> JSpaceRequest {
        JSpaceRequest(
            uuid: uuid, command: "subscribe", parameters: ["client": JSpaceBridgeNames.clientName])
    }

    static func unsubscribe(uuid: String = UUID().uuidString) -> JSpaceRequest {
        JSpaceRequest(
            uuid: uuid, command: "unsubscribe",
            parameters: ["client": JSpaceBridgeNames.clientName])
    }

    static func getState(uuid: String = UUID().uuidString) -> JSpaceRequest {
        JSpaceRequest(uuid: uuid, command: "getState", parameters: [:])
    }

    static func killProcess(pid: Int, uuid: String = UUID().uuidString) -> JSpaceRequest {
        JSpaceRequest(uuid: uuid, command: "killProcess", parameters: ["pid": String(pid)])
    }

    static func killPort(pid: Int, port: Int, uuid: String = UUID().uuidString) -> JSpaceRequest {
        JSpaceRequest(
            uuid: uuid, command: "killPort",
            parameters: ["pid": String(pid), "port": String(port)])
    }

    static func flushDNS(uuid: String = UUID().uuidString) -> JSpaceRequest {
        JSpaceRequest(uuid: uuid, command: "flushDNS", parameters: [:])
    }

    static func purgeRAM(uuid: String = UUID().uuidString) -> JSpaceRequest {
        JSpaceRequest(uuid: uuid, command: "purgeRAM", parameters: [:])
    }

    static func openPopover(_ tab: JSpacePopoverTab, uuid: String = UUID().uuidString)
        -> JSpaceRequest
    {
        JSpaceRequest(uuid: uuid, command: "openPopover", parameters: ["tab": tab.rawValue])
    }

    static func openDashboard(uuid: String = UUID().uuidString) -> JSpaceRequest {
        JSpaceRequest(uuid: uuid, command: "openDashboard", parameters: [:])
    }

    /// The request as the bridge expects it: compact JSON, keys sorted.
    func json() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - Actions

/// A user-facing action from the System tab. Each maps to one request.
enum JSpaceAction: Equatable, Sendable {
    case killProcess(pid: Int, name: String)
    case killPort(pid: Int, port: Int)
    case flushDNS
    case purgeRAM
    case openPopover
    case openDashboard

    func request(uuid: String = UUID().uuidString) -> JSpaceRequest {
        switch self {
        case .killProcess(let pid, _): .killProcess(pid: pid, uuid: uuid)
        case .killPort(let pid, let port): .killPort(pid: pid, port: port, uuid: uuid)
        case .flushDNS: .flushDNS(uuid: uuid)
        case .purgeRAM: .purgeRAM(uuid: uuid)
        case .openPopover: .openPopover(.system, uuid: uuid)
        case .openDashboard: .openDashboard(uuid: uuid)
        }
    }

    /// Shown while the request is in flight.
    var pendingText: String {
        switch self {
        case .killProcess(_, let name): "Đang dừng \(name)…"
        case .killPort(_, let port): "Đang dừng cổng \(port)…"
        case .flushDNS: "Đang xoá cache DNS…"
        case .purgeRAM: "Đang giải phóng RAM…"
        case .openPopover, .openDashboard: "Đang mở JSpace…"
        }
    }

    /// Shown when JSpace replied without an error and no `actionDone` followed.
    var successText: String {
        switch self {
        case .killProcess(_, let name): "Đã dừng \(name)"
        case .killPort(_, let port): "Đã dừng cổng \(port)"
        case .flushDNS: "Đã xoá cache DNS"
        case .purgeRAM: "Đã giải phóng RAM"
        case .openPopover, .openDashboard: "Đã mở JSpace"
        }
    }

    /// Opening JSpace's UI has no `actionDone` event; the reply settles it.
    var expectsActionDone: Bool {
        switch self {
        case .openPopover, .openDashboard: false
        default: true
        }
    }
}

/// The result line under the quick actions.
struct JSpaceActionStatus: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case pending, succeeded, failed
    }

    var phase: Phase
    var text: String
}

enum JSpaceErrorText {
    /// `errorMessage` (human, Vietnamese) when JSpace sent one, else a text for
    /// the machine `error`.
    static func text(error: String?, errorMessage: String?) -> String? {
        if let message = errorMessage, !message.isEmpty { return message }
        guard let error, !error.isEmpty else { return nil }
        switch error {
        case "protected": return "Tiến trình hệ thống được bảo vệ"
        case "badParameters": return "Tham số không hợp lệ"
        case "unknownCommand": return "JSpace không hỗ trợ lệnh này"
        case "failed": return "Thao tác thất bại"
        default: return "Lỗi: \(error)"
        }
    }
}

// MARK: - Inbox

/// Folds incoming state messages into what the notch shows, and decides
/// whether JSpace counts as connected. Pure, so the rules can be tested
/// without a notification center or a clock.
struct JSpaceInbox: Equatable {
    /// No state for this long means JSpace is gone (or the lease lapsed).
    static let defaultStaleAfter: TimeInterval = 25

    enum Outcome: Equatable {
        /// Not a message for this app (v mismatch is already filtered by parse).
        case ignored
        /// A broadcast or someone else's reply: the state was applied.
        case updated
        /// A reply to one of this app's requests. `error` is the text to show
        /// when the request failed, nil when it succeeded.
        case reply(uuid: String, error: String?)
    }

    let staleAfter: TimeInterval
    private(set) var state: JSpaceState?
    private(set) var lastStateAt: Date?

    init(staleAfter: TimeInterval = JSpaceInbox.defaultStaleAfter) {
        self.staleAfter = staleAfter
    }

    /// `ownRequestIDs` are the uuids of requests this app posted. JSpace
    /// replies to every client's requests on the same name; another client's
    /// reply still carries the live state, but its error is not ours to show.
    mutating func accept(_ message: JSpaceStateMessage, ownRequestIDs: Set<String>, now: Date)
        -> Outcome
    {
        if let newState = message.state {
            state = newState
            lastStateAt = now
        }
        if let id = message.uuid, ownRequestIDs.contains(id) {
            return .reply(
                uuid: id,
                error: JSpaceErrorText.text(error: message.error, errorMessage: message.errorMessage))
        }
        return message.state == nil ? .ignored : .updated
    }

    /// True while the last state is younger than `staleAfter`.
    func isFresh(now: Date) -> Bool {
        guard let lastStateAt else { return false }
        return now.timeIntervalSince(lastStateAt) < staleAfter
    }

    /// When the current state goes stale; nil without one.
    var staleDate: Date? { lastStateAt?.addingTimeInterval(staleAfter) }

    mutating func reset() {
        self = JSpaceInbox(staleAfter: staleAfter)
    }
}

// MARK: - Confirm step

/// The two-tap confirm for kills: the first tap arms a target, a second tap on
/// the same target within `window` fires. Pure; the view drives it.
struct JSpaceConfirmGate: Equatable {
    static let window: TimeInterval = 3

    private(set) var armed: String?
    private(set) var armedAt: Date?

    func isArmed(_ key: String, now: Date) -> Bool {
        guard armed == key, let armedAt else { return false }
        return now.timeIntervalSince(armedAt) < Self.window
    }

    /// Returns true when this tap should perform the action.
    mutating func tap(_ key: String, now: Date) -> Bool {
        if isArmed(key, now: now) {
            disarm()
            return true
        }
        armed = key
        armedAt = now
        return false
    }

    mutating func disarm() {
        armed = nil
        armedAt = nil
    }
}

// MARK: - Formatting

/// How hot a percentage reads in the notch: neutral, warm, hot.
enum JSpaceLoadLevel: Equatable, Sendable {
    case normal, elevated, high

    /// CPU: under 50 % normal, under 80 % elevated, else high.
    static func cpu(_ percent: Double?) -> JSpaceLoadLevel {
        level(percent, elevated: 50, high: 80)
    }

    /// RAM pressure: under 60 % normal, under 80 % elevated, else high
    /// (JSpace alerts at 80 %).
    static func pressure(_ percent: Double?) -> JSpaceLoadLevel {
        level(percent, elevated: 60, high: 80)
    }

    /// Disk used fraction (0…1): under 85 % normal, under 92 % elevated.
    static func diskUsed(_ fraction: Double?) -> JSpaceLoadLevel {
        level(fraction.map { $0 * 100 }, elevated: 85, high: 92)
    }

    private static func level(_ value: Double?, elevated: Double, high: Double) -> JSpaceLoadLevel {
        guard let value, value.isFinite else { return .normal }
        if value >= high { return .high }
        if value >= elevated { return .elevated }
        return .normal
    }
}

enum JSpaceFormat {
    /// "23%", "—" when unknown. Clamped to 0…999 so the width stays bounded.
    static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return "\(Int(min(max(value, 0), 999).rounded()))%"
    }

    /// A compact speed that fits four or five characters:
    /// "0B", "512B", "12K", "1.2M", "34M", "1.1G" (decimal units, per second).
    static func speed(_ bytesPerSecond: Double?) -> String {
        guard let bps = bytesPerSecond, bps.isFinite, bps >= 0 else { return "—" }
        let units = ["B", "K", "M", "G", "T"]
        var value = bps
        var index = 0
        // Promote before rounding could print "1000K".
        while value >= 999.5 && index < units.count - 1 {
            value /= 1000
            index += 1
        }
        if index == 0 { return "\(Int(value.rounded()))B" }
        return value < 9.95
            ? String(format: "%.1f%@", value, units[index])
            : "\(Int(value.rounded()))\(units[index])"
    }

    /// "11.2/16 GB", "—" when unknown.
    static func gbPair(used: Double?, total: Double?) -> String {
        guard let used, let total else { return "—" }
        return "\(oneDecimal(used))/\(oneDecimal(total)) GB"
    }

    /// Free space in four characters for the closed notch:
    /// "8.5G", "120G", "1.2T" (JSpace's GB = 10⁹ bytes), "—" when unknown.
    static func compactGB(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "—" }
        if value >= 999.5 {
            let tb = value / 1000
            return tb < 9.95 ? String(format: "%.1fT", tb) : "\(Int(tb.rounded()))T"
        }
        return value < 9.95 ? String(format: "%.1fG", value) : "\(Int(value.rounded()))G"
    }

    /// Watts in up to five characters: "8.1W", "65W"; signed: "+12W", "−3.2W", "0W".
    static func watts(_ value: Double?, signed: Bool = false) -> String {
        guard let value, value.isFinite else { return "—" }
        let magnitude = abs(value)
        if magnitude < 0.05 { return "0W" }
        let body = magnitude < 9.95 ? String(format: "%.1f", magnitude) : "\(Int(magnitude.rounded()))"
        let sign = signed ? (value > 0 ? "+" : "−") : (value < 0 ? "−" : "")
        return "\(sign)\(body)W"
    }

    /// "120 GB" free, "—" when unknown.
    static func gb(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return value >= 100 ? "\(Int(value.rounded())) GB" : "\(oneDecimal(value)) GB"
    }

    /// "2.1 GB" from 1000 MB up (JSpace's GB = 10⁹ bytes), else "812 MB".
    static func megabytes(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        return value >= 1000 ? "\(oneDecimal(value / 1000)) GB" : "\(Int(value.rounded())) MB"
    }

    private static func oneDecimal(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
    }
}

/// Plain-language reading of a power sample (tooltips, accessibility).
enum JSpacePowerText {
    static func explanation(_ p: JSpacePower) -> String {
        guard p.external else {
            return "On battery: the Mac is drawing \(JSpaceFormat.watts(p.loadW))."
        }
        var text = "Charger gives \(JSpaceFormat.watts(p.inW))"
        if let rated = p.adapterRatedW { text += " of its \(Int(rated)) W" }
        text += ": Mac uses \(JSpaceFormat.watts(p.loadW))"
        if p.batteryW > 0.05 {
            text += ", battery takes \(JSpaceFormat.watts(p.batteryW))"
        } else if p.batteryW < -0.05 {
            text += ", and the battery adds \(JSpaceFormat.watts(-p.batteryW)) because the charger is not enough"
        } else if !p.fullyCharged {
            text += ", battery is held (optimized charging / charge limit)"
        }
        if let loss = p.lossW, loss > 0.05 { text += ", \(JSpaceFormat.watts(loss)) lost in conversion" }
        return text + "."
    }
}
