//
//  JSpaceDisplaySettings.swift
//  boringNotch
//
//  How the JSpace numbers look, as the user set it in Settings › JSpace:
//    • warning colours — per number on/off, orange-from / red-from thresholds,
//      the two colours, a master switch and the power / battery colours;
//    • the closed notch's arrangement — which side of the camera each number
//      sits on, in which order (nil = the automatic layout).
//  Defaults reproduce what the notch showed before these settings existed.
//

import AppKit
import Defaults
import SwiftUI

// MARK: - Colours

/// A colour that survives `Codable` (SwiftUI's `Color` doesn't).
struct JSpaceRGBA: Codable, Hashable, Sendable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    init(_ color: Color) {
        // Pattern colours don't convert; white in sRGB, not `.white` (a grey
        // colour, whose redComponent throws).
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        self.init(r: ns.redComponent, g: ns.greenComponent, b: ns.blueComponent, a: ns.alphaComponent)
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
}

/// When one number turns orange (`elevated`) and red (`high`), in percent.
struct JSpaceThresholdRule: Codable, Hashable, Sendable {
    var on: Bool = true
    var elevated: Double
    var high: Double

    /// `high` below `elevated` counts as `elevated`: red never comes first.
    func level(_ value: Double?) -> JSpaceLoadLevel {
        guard on, let value, value.isFinite else { return .normal }
        if value >= max(high, elevated) { return .high }
        if value >= elevated { return .elevated }
        return .normal
    }
}

enum JSpaceColorMetric: CaseIterable, Sendable {
    case cpu, gpu, ram, disk
}

struct JSpaceColorSettings: Codable, Hashable, Sendable, Defaults.Serializable {
    /// Master switch: off paints every number neutral.
    var enabled = true
    /// nil: SwiftUI's `.orange` / `.red`, as the notch always drew them.
    var elevatedColor: JSpaceRGBA?
    var highColor: JSpaceRGBA?
    var cpu = JSpaceThresholdRule(elevated: 50, high: 80)
    var gpu = JSpaceThresholdRule(elevated: 50, high: 80)
    var ram = JSpaceThresholdRule(elevated: 60, high: 80)
    /// Percent of the disk used.
    var disk = JSpaceThresholdRule(elevated: 85, high: 92)
    /// Yellow power, green / orange battery.
    var powerColors = true

    init() {}

    /// Keys added later decode to their defaults, so a saved choice survives.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = JSpaceColorSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        elevatedColor = try c.decodeIfPresent(JSpaceRGBA.self, forKey: .elevatedColor)
        highColor = try c.decodeIfPresent(JSpaceRGBA.self, forKey: .highColor)
        cpu = try c.decodeIfPresent(JSpaceThresholdRule.self, forKey: .cpu) ?? d.cpu
        gpu = try c.decodeIfPresent(JSpaceThresholdRule.self, forKey: .gpu) ?? d.gpu
        ram = try c.decodeIfPresent(JSpaceThresholdRule.self, forKey: .ram) ?? d.ram
        disk = try c.decodeIfPresent(JSpaceThresholdRule.self, forKey: .disk) ?? d.disk
        powerColors = try c.decodeIfPresent(Bool.self, forKey: .powerColors) ?? d.powerColors
    }

    subscript(_ metric: JSpaceColorMetric) -> JSpaceThresholdRule {
        get {
            switch metric {
            case .cpu: cpu
            case .gpu: gpu
            case .ram: ram
            case .disk: disk
            }
        }
        set {
            switch metric {
            case .cpu: cpu = newValue
            case .gpu: gpu = newValue
            case .ram: ram = newValue
            case .disk: disk = newValue
            }
        }
    }

    /// `value` is a percentage, except `.disk`: the used fraction (0…1).
    func level(_ metric: JSpaceColorMetric, _ value: Double?) -> JSpaceLoadLevel {
        guard enabled else { return .normal }
        let percent = metric == .disk ? value.map { $0 * 100 } : value
        return self[metric].level(percent)
    }

    /// The colour of a warning level; `.normal` is the neutral number colour.
    func color(for level: JSpaceLoadLevel) -> Color {
        switch level {
        case .normal: .white.opacity(0.85)
        case .elevated: elevatedColor?.color ?? .orange
        case .high: highColor?.color ?? .red
        }
    }

    func tint(_ metric: JSpaceColorMetric, _ value: Double?) -> Color {
        color(for: level(metric, value))
    }

    var showsPowerColors: Bool { enabled && powerColors }

    /// What the drawing code uses: the saved settings.
    static var current: JSpaceColorSettings { Defaults[.jspaceColors] }
}

// MARK: - Closed-notch arrangement

/// One number the user can place on the closed notch.
enum JSpaceItem: String, Codable, CaseIterable, Sendable {
    case network, ram, disk, cpu, gpu, power
}

enum JSpaceSide: Sendable {
    case left, right
}

/// Which side of the camera each number sits on, outer edge first on the
/// left, camera edge first on the right. Always holds every item exactly once;
/// unticked items keep their place while hidden.
struct JSpaceArrangement: Codable, Hashable, Sendable, Defaults.Serializable {
    private(set) var left: [JSpaceItem]
    private(set) var right: [JSpaceItem]

    /// Drops duplicates (first wins) and puts missing items on the right.
    init(left: [JSpaceItem], right: [JSpaceItem]) {
        var seen = Set<JSpaceItem>()
        self.left = left.filter { seen.insert($0).inserted }
        var right = right.filter { seen.insert($0).inserted }
        right += JSpaceItem.allCases.filter { !seen.contains($0) }
        self.right = right
    }

    /// Unknown names (from a newer build) are dropped, then repaired as above.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let left = (try c.decodeIfPresent([String].self, forKey: .left) ?? []).compactMap(JSpaceItem.init)
        let right = (try c.decodeIfPresent([String].self, forKey: .right) ?? []).compactMap(JSpaceItem.init)
        self.init(left: left, right: right)
    }

    func items(on side: JSpaceSide) -> [JSpaceItem] {
        side == .left ? left : right
    }

    /// `item` moved to `side`, before `before` (or at the end when nil).
    func moving(_ item: JSpaceItem, to side: JSpaceSide, before: JSpaceItem?) -> JSpaceArrangement {
        guard item != before else { return self }
        var l = left.filter { $0 != item }
        var r = right.filter { $0 != item }
        func insert(into list: inout [JSpaceItem]) {
            if let before, let i = list.firstIndex(of: before) { list.insert(item, at: i) } else { list.append(item) }
        }
        if side == .left { insert(into: &l) } else { insert(into: &r) }
        return JSpaceArrangement(left: l, right: r)
    }
}

extension Defaults.Keys {
    static let jspaceColors = Key<JSpaceColorSettings>("jspaceColors", default: JSpaceColorSettings())
    /// nil: the automatic layout (`JSpaceIndicatorLayout.wings`).
    static let jspaceClosedArrangement = Key<JSpaceArrangement?>("jspaceClosedArrangement", default: nil)
}
