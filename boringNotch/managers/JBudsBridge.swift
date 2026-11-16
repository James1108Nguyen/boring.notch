//
//  JBudsBridge.swift
//  boringNotch
//
//  Message types for the J-Buds bridge. J-Buds is the user's own menu bar app
//  for the EarFun Air Pro 4 earbuds; it owns the Bluetooth connection and
//  exposes the earbuds to other apps through two DistributedNotificationCenter
//  names, carrying a JSON string in the notification's `object`.
//
//  These types are a deliberate copy of the wire format, not an import of
//  J-Buds' EarFunKit: this app has no Bluetooth entitlement and must not pick
//  up a package dependency on the earbud protocol just to read a few integers.
//  The raw ints in the state are kept as ints, so a value a future J-Buds
//  version adds never breaks decoding; the typed accessors return nil for it.
//
//  The wire format (v1) is documented in J-Buds' docs/bridge.md.
//

import Foundation

enum JBudsBridgeNames {
    static let request = "com.jamesnguyen.JBuds.request"
    static let state = "com.jamesnguyen.JBuds.state"
    static let appBundleID = "com.jamesnguyen.JBuds"
}

// MARK: - Enums

enum JBudsNoiseMode: Int, CaseIterable, Sendable {
    case off = 0
    case anc = 1
    case ambient = 2

    /// The name used in request `parameters`.
    var wireName: String {
        switch self {
        case .off: return "off"
        case .anc: return "anc"
        case .ambient: return "ambient"
        }
    }

    var label: String {
        switch self {
        case .off: return "Off"
        case .anc: return "Noise Cancellation"
        case .ambient: return "Transparency"
        }
    }

    var symbolName: String {
        switch self {
        case .off: return "person.fill"
        case .anc: return "person.and.background.striped.horizontal"
        case .ambient: return "person.and.background.dotted"
        }
    }

    /// Off, Noise Cancellation, Transparency, Off.
    var next: JBudsNoiseMode {
        switch self {
        case .off: return .anc
        case .anc: return .ambient
        case .ambient: return .off
        }
    }
}

enum JBudsAncType: Int, CaseIterable, Sendable {
    // Declared in display order; the raw values are the earbuds' own.
    case strong = 2
    case balanced = 3
    case adaptive = 4
    case earAdaptive = 0
    case wind = 1

    /// The name used in request `parameters`.
    var cliName: String {
        switch self {
        case .strong: return "strong"
        case .balanced: return "balanced"
        case .adaptive: return "adaptive"
        case .earAdaptive: return "ear"
        case .wind: return "wind"
        }
    }

    var label: String {
        switch self {
        case .strong: return "Strong"
        case .balanced: return "Balanced"
        case .adaptive: return "Adaptive (environment)"
        case .earAdaptive: return "Adaptive (ear)"
        case .wind: return "Wind"
        }
    }
}

enum JBudsTransparencyType: Int, CaseIterable, Sendable {
    case standard = 0
    case natural = 1

    /// The name used in request `parameters`.
    var cliName: String {
        switch self {
        case .standard: return "default"
        case .natural: return "natural"
        }
    }

    var label: String {
        switch self {
        case .standard: return "Default"
        case .natural: return "Natural"
        }
    }
}

// MARK: - State

struct JBudsState: Decodable, Equatable, Sendable {
    var connected: Bool
    var deviceName: String?
    var noiseMode: Int?
    var ancType: Int?
    var transparencyType: Int?
    var batteryLeft: Int?
    var batteryRight: Int?
    var batteryCase: Int?
    var firmware: String?

    var mode: JBudsNoiseMode? { noiseMode.flatMap(JBudsNoiseMode.init(rawValue:)) }
    var anc: JBudsAncType? { ancType.flatMap(JBudsAncType.init(rawValue:)) }
    var transparency: JBudsTransparencyType? {
        transparencyType.flatMap(JBudsTransparencyType.init(rawValue:))
    }
}

struct JBudsStateMessage: Decodable, Equatable, Sendable {
    var v: Int
    var uuid: String?
    var pending: Bool
    var error: String?
    var errorMessage: String?
    var state: JBudsState

    /// Returns nil for invalid JSON, a message of another shape, or `v != 1`.
    static func parse(_ text: String) -> JBudsStateMessage? {
        guard let data = text.data(using: .utf8),
            let message = try? JSONDecoder().decode(JBudsStateMessage.self, from: data),
            message.v == 1
        else { return nil }
        return message
    }
}

// MARK: - Requests

struct JBudsRequest: Encodable, Equatable, Sendable {
    var v = 1
    var uuid: String
    var command: String
    var parameters: [String: String]

    static func getState(uuid: String = UUID().uuidString) -> JBudsRequest {
        JBudsRequest(uuid: uuid, command: "getState", parameters: [:])
    }

    static func showPanel(uuid: String = UUID().uuidString) -> JBudsRequest {
        JBudsRequest(uuid: uuid, command: "showPanel", parameters: [:])
    }

    static func cycle(uuid: String = UUID().uuidString) -> JBudsRequest {
        JBudsRequest(uuid: uuid, command: "cycle", parameters: [:])
    }

    static func setNoiseMode(_ mode: JBudsNoiseMode, uuid: String = UUID().uuidString)
        -> JBudsRequest
    {
        JBudsRequest(uuid: uuid, command: "setNoiseMode", parameters: ["mode": mode.wireName])
    }

    static func setAncType(_ type: JBudsAncType, uuid: String = UUID().uuidString) -> JBudsRequest {
        JBudsRequest(uuid: uuid, command: "setAncType", parameters: ["ancType": type.cliName])
    }

    static func setTransparencyType(
        _ type: JBudsTransparencyType, uuid: String = UUID().uuidString
    ) -> JBudsRequest {
        JBudsRequest(
            uuid: uuid, command: "setTransparencyType",
            parameters: ["transparencyType": type.cliName])
    }

    /// The request as the bridge expects it: compact JSON, keys sorted.
    func json() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - Inbox

/// The earbuds connected to or disconnected from the Mac while J-Buds was running.
enum JBudsConnectionEvent: Equatable, Sendable {
    case connected, disconnected
}

/// Folds incoming state messages into what the notch shows, and decides when
/// a mode change or a connection change deserves an announcement (the
/// closed-notch HUD). Pure, so the rules can be tested without a notification
/// center.
struct JBudsInbox: Equatable {
    enum Outcome: Equatable {
        /// A reply to a request this app did not make; nothing changed.
        case ignored
        /// The state was applied. `announce` is set only when J-Buds confirmed
        /// a different mode than the one confirmed before. `connection` is set
        /// only when `connected` flipped between two messages seen since the
        /// last reset; never on the first one. They never come together: a
        /// connected flip follows a disconnected message, which cleared the
        /// confirmed mode, so `announce` is nil on a flip. `accept` still
        /// returns nil `announce` explicitly as a guard on that invariant.
        case updated(announce: JBudsNoiseMode?, connection: JBudsConnectionEvent? = nil)
    }

    private(set) var state: JBudsState?
    private(set) var pending = false
    private(set) var lastError: String?
    /// The last mode J-Buds confirmed while connected; nil until the first one
    /// and after a disconnect, so a first message or a reconnect never announces.
    private var confirmedMode: JBudsNoiseMode?
    /// `connected` of the last accepted message; nil until the first one and
    /// after `reset()`, so J-Buds' start, launch or quit is never a "flip".
    private var lastConnected: Bool?

    /// `ownRequestIDs` are the uuids of requests this app has posted. A reply
    /// with any other uuid is a ledger replay for another client and can be
    /// older than the live state, so it is dropped.
    mutating func accept(_ message: JBudsStateMessage, ownRequestIDs: Set<String>) -> Outcome {
        if let id = message.uuid, !ownRequestIDs.contains(id) { return .ignored }

        state = message.state
        if message.uuid == nil {
            // Replies always carry pending: false; only broadcasts know.
            pending = message.pending
        } else {
            lastError = message.errorMessage ?? message.error
        }

        let connected = message.state.connected
        var connection: JBudsConnectionEvent?
        if let was = lastConnected, was != connected {
            connection = connected ? .connected : .disconnected
        }
        lastConnected = connected

        guard connected else {
            confirmedMode = nil
            return .updated(announce: nil, connection: connection)
        }
        guard !pending, let mode = message.state.mode else {
            return .updated(announce: nil, connection: connection)
        }

        // The mode is the baseline either way; a connection event takes the
        // message's one announcement.
        let announce = confirmedMode.flatMap { $0 != mode ? mode : nil }
        confirmedMode = mode
        return .updated(announce: connection == nil ? announce : nil, connection: connection)
    }

    /// J-Buds quit: forget everything.
    mutating func reset() {
        self = JBudsInbox()
    }
}
