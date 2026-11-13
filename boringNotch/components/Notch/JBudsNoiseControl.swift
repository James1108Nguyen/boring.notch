//
//  JBudsNoiseControl.swift
//  boringNotch
//
//  The earbuds' noise-mode surface in the notch. This file holds the closed-
//  notch HUD helpers; the open-notch slot views are added next to them.
//
//  The HUD reuses the OSD's inline layout (icon and title on the left wing,
//  detail on the right) but is not a slider: it shows the confirmed mode's name
//  and the earbuds' battery. `.earbuds` is deliberately not an OSD type in
//  `BoringHeader.isOSDType`: the open notch already shows the control.
//

import AppKit
import SwiftUI

enum JBudsHUD {
    /// The OSD's left and right wings are 100 pt for every stock type.
    private static let stockWingWidth: CGFloat = 100

    /// The font `InlineOSD` uses for the left text (`.subheadline`, `.medium`).
    private static var titleFont: NSFont {
        NSFont.systemFont(
            ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .medium)
    }

    /// Wing width for the inline OSD. Stock types keep 100 pt. The earbuds' wing
    /// is measured so "Noise Cancellation" (100.1 pt at 11 pt, measured
    /// 2026-11-13) shows in full: icon 20 + spacing 5 + text + 12 for the
    /// `InlineOSD` shrink when not hovered + 2 of slack.
    static func inlineWingWidth(for type: SneakContentType) -> CGFloat {
        guard type == .earbuds else { return stockWingWidth }
        let longest = JBudsNoiseMode.allCases
            .map { ($0.label as NSString).size(withAttributes: [.font: titleFont]).width }
            .max() ?? 0
        return ceil(20 + 5 + longest + 12 + 2)
    }

    /// The mode label for the HUD's `value` (the mode's raw value), or
    /// "Earbuds" for a value that is no mode.
    static func title(forValue value: CGFloat) -> String {
        JBudsNoiseMode(rawValue: Int(value))?.label ?? "Earbuds"
    }

    /// "L 100 · R 100", "R 96" when the left is unknown, "" when both are.
    static func batteryText(_ state: JBudsState?) -> String {
        var parts: [String] = []
        if let left = state?.batteryLeft { parts.append("L \(left)") }
        if let right = state?.batteryRight { parts.append("R \(right)") }
        return parts.joined(separator: " · ")
    }
}
