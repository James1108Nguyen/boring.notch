//
//  JBudsNoiseControl.swift
//  boringNotch
//
//  The earbuds' noise-mode surface in the notch: the closed-notch HUD helpers,
//  and the open-notch "Noise control" slot with its picker popover.
//
//  The HUD reuses the OSD's inline layout (icon and title on the left wing,
//  detail on the right) but is not a slider: it shows the confirmed mode's name
//  and the earbuds' battery. `.earbuds` is deliberately not an OSD type in
//  `BoringHeader.isOSDType`: the open notch already shows the control.
//

import AppKit
import SwiftUI

enum JBudsHUD {
    /// The earbuds sneak peek's `value` is a mode's raw value (0 to 2) for a
    /// mode HUD. A connection HUD uses values that cannot be a mode, so the
    /// same `.earbuds` type carries both without a new rendering path.
    static let connectedValue: CGFloat = 10
    static let disconnectedValue: CGFloat = 11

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
        let values = JBudsNoiseMode.allCases.map { CGFloat($0.rawValue) }
            + [connectedValue, disconnectedValue]
        let titles = values.map(title(forValue:))
        let longest = titles
            .map { ($0 as NSString).size(withAttributes: [.font: titleFont]).width }
            .max() ?? 0
        return ceil(20 + 5 + longest + 12 + 2)
    }

    /// The left wing's text for the HUD's `value`: the mode's label for a mode,
    /// "Connected" / "Disconnected" for a connection value, else "Earbuds".
    static func title(forValue value: CGFloat) -> String {
        guard value.isFinite else { return "Earbuds" }
        if value == connectedValue { return "Connected" }
        if value == disconnectedValue { return "Disconnected" }
        return JBudsNoiseMode(rawValue: Int(value))?.label ?? "Earbuds"
    }

    /// The glyph is dimmed for "Disconnected", like the slot's unavailable state.
    static func glyphOpacity(forValue value: CGFloat) -> Double {
        value == disconnectedValue ? JBudsSlotPresentation.dimmedOpacity : 1
    }

    /// The right wing's text: the battery for a mode or "Connected", nothing for
    /// "Disconnected".
    static func detailText(forValue value: CGFloat, state: JBudsState?) -> String {
        value == disconnectedValue ? "" : batteryText(state)
    }

    /// "L 100 · R 100", "R 96" when the left is unknown, "" when both are.
    static func batteryText(_ state: JBudsState?) -> String {
        var parts: [String] = []
        if let left = state?.batteryLeft { parts.append("L \(left)") }
        if let right = state?.batteryRight { parts.append("R \(right)") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Open-notch slot

/// What the Noise control slot shows and what a click does, decided from
/// J-Buds' availability and state alone so the table can be tested without a
/// view. A mode is only ever shown as current once J-Buds confirmed it; while a
/// change is pending the slot shows the target, pulsing.
struct JBudsSlotPresentation: Equatable {
    enum Action: Equatable { case none, openSettings, openJBuds, showPicker }

    var hidden: Bool
    var symbol: String
    var dimmed: Bool
    /// An "unavailable" badge composited over the glyph, set exactly when the
    /// slot is dimmed: opacity alone was too subtle in the dark notch, and
    /// SF Symbols has no slashed `airpods.pro`.
    var badge: String?
    var pulsing: Bool
    var help: String
    var action: Action

    static let earbudsSymbol = "airpods.pro"
    static let unavailableBadge = "xmark.circle.fill"
    /// The dimmed glyph's opacity (0.45 was too close to normal to notice).
    static let dimmedOpacity: Double = 0.35

    /// The control row with the Noise control slot in it, for the Earbuds pane's
    /// "Add to the control row". A row that has it is returned unchanged;
    /// otherwise it takes shuffle's place (the user's choice), else the first
    /// empty slot, else a new last slot if the row is under `limit`, else the
    /// last slot's place.
    static func placingNoiseControl(in slots: [MusicControlButton], limit: Int)
        -> [MusicControlButton]
    {
        guard !slots.contains(.noiseControl) else { return slots }
        var result = slots
        if let index = result.firstIndex(of: .shuffle) ?? result.firstIndex(of: .none) {
            result[index] = .noiseControl
        } else if result.count < limit || result.isEmpty {
            result.append(.noiseControl)
        } else {
            result[result.count - 1] = .noiseControl
        }
        return result
    }

    static func make(
        availability: JBudsManager.Availability, state: JBudsState?, pendingTarget: JBudsNoiseMode?,
        externalPending: Bool = false
    ) -> JBudsSlotPresentation {
        func dimmedEarbuds(_ help: String, _ action: Action) -> JBudsSlotPresentation {
            JBudsSlotPresentation(
                hidden: false, symbol: earbudsSymbol, dimmed: true, badge: unavailableBadge,
                pulsing: false, help: help, action: action)
        }
        switch availability {
        case .disabled:
            return dimmedEarbuds("Turn on J-Buds in Settings › Earbuds", .openSettings)
        case .notInstalled:
            return JBudsSlotPresentation(
                hidden: true, symbol: "", dimmed: false, badge: nil, pulsing: false, help: "",
                action: .none)
        case .notRunning:
            return dimmedEarbuds("Open J-Buds", .openJBuds)
        case .running:
            guard let state, state.connected else {
                return dimmedEarbuds("Earbuds not connected", .showPicker)
            }
            if let target = pendingTarget {
                return JBudsSlotPresentation(
                    hidden: false, symbol: target.symbolName, dimmed: false, badge: nil,
                    pulsing: true, help: "Switching to \(target.label)", action: .showPicker)
            }
            // A change from outside the notch: the state may already carry the
            // earbuds' echo of the new mode, which J-Buds has not confirmed.
            if externalPending {
                return JBudsSlotPresentation(
                    hidden: false, symbol: state.mode?.symbolName ?? earbudsSymbol, dimmed: false,
                    badge: nil, pulsing: true, help: "Switching…", action: .showPicker)
            }
            return JBudsSlotPresentation(
                hidden: false, symbol: state.mode?.symbolName ?? earbudsSymbol, dimmed: false,
                badge: nil, pulsing: false, help: state.mode?.label ?? "Earbuds", action: .showPicker)
        }
    }
}

/// The Noise control slot for a control row, a copy of `MediaOutputSlotButton`'s
/// structure: a button whose popover is a picker, closed 350 ms after the
/// pointer leaves both, and which keeps the notch open (`vm.isPopoverActive`)
/// while it is shown. Both layouts reach it through `MusicControlSlotButton`.
struct NoiseControlSlotButton: View {
    @EnvironmentObject private var vm: BoringViewModel
    private let manager = JBudsManager.shared
    @State private var showingPicker = false
    @State private var isHoveringButton = false
    @State private var isHoveringPopover = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        let slot = JBudsSlotPresentation.make(
            availability: manager.availability, state: manager.state,
            pendingTarget: manager.pendingTarget, externalPending: manager.externalPending)

        Group {
            if slot.hidden {
                Color.clear.frame(height: 1).accessibilityHidden(true)
            } else {
                HoverButton(icon: slot.symbol, scale: .medium) {
                    click(slot.action)
                }
                .opacity(slot.dimmed ? JBudsSlotPresentation.dimmedOpacity : 1)
                .overlay(alignment: .bottomTrailing) {
                    // Outside the dimming, so the badge stays crisp on the faded glyph.
                    if let badge = slot.badge {
                        Image(systemName: badge)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color.black, Color.white)
                            .font(.system(size: 11, weight: .bold))
                            .padding(.trailing, 3)
                            .padding(.bottom, 3)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .symbolEffect(.pulse, isActive: slot.pulsing)
                .help(slot.help)
                .accessibilityLabel("Noise control")
                .accessibilityValue(slot.help)
                .onHover { hovering in
                    isHoveringButton = hovering
                    if hovering {
                        hideTask?.cancel()
                        hideTask = nil
                    } else {
                        scheduleHideIfNeeded()
                    }
                }
                .popover(isPresented: $showingPicker, arrowEdge: .bottom) {
                    NoiseControlPicker(manager: manager) {
                        showingPicker = false
                    }
                    .onHover { hovering in
                        isHoveringPopover = hovering
                        if hovering {
                            hideTask?.cancel()
                            hideTask = nil
                        } else {
                            scheduleHideIfNeeded()
                        }
                    }
                }
            }
        }
        // The notch just opened; a broadcast may have been dropped while it was closed.
        .onAppear { manager.refresh() }
        .onChange(of: slot.action) { _, action in
            // J-Buds quit or the integration was turned off while it was open.
            if action != .showPicker { showingPicker = false }
        }
        .onChange(of: showingPicker) { _, isShowing in
            vm.isPopoverActive = isShowing
        }
        .onDisappear {
            hideTask?.cancel()
            hideTask = nil
            vm.isPopoverActive = false
        }
    }

    private func click(_ action: JBudsSlotPresentation.Action) {
        switch action {
        case .none:
            break
        case .openSettings:
            SettingsNavigation.shared.requestedTab = .earbuds
            SettingsWindowController.shared.showWindow()
        case .openJBuds:
            manager.openJBuds()
        case .showPicker:
            showingPicker.toggle()
        }
    }

    private func scheduleHideIfNeeded() {
        if isHoveringButton || isHoveringPopover { return }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await MainActor.run { withAnimation { showingPicker = false } }
        }
    }
}

/// The popover: the three modes (as in J-Buds' own popover, with round glyphs),
/// the type choices of the active mode, and a way into the full J-Buds panel.
/// Rows are disabled while a change is pending or the earbuds are not connected,
/// and the ✓ marks only the mode J-Buds confirmed.
struct NoiseControlPicker: View {
    let manager: JBudsManager
    let onShowPanel: () -> Void

    private let rowCornerRadius: CGFloat = 8
    private let badgeSize: CGFloat = 24

    private var state: JBudsState? { manager.state }
    private var isConnected: Bool { state?.connected == true }
    private var isPending: Bool { manager.pendingTarget != nil }
    private var isInteractive: Bool { manager.availability == .running && isConnected && !isPending }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            divider
            VStack(spacing: 2) {
                ForEach(JBudsNoiseMode.allCases, id: \.self) { modeRow($0) }
            }
            .padding(8)
            if isConnected, let mode = state?.mode, mode != .off {
                divider
                typeRow(for: mode)
            }
            divider
            footer
        }
        .frame(width: 300)
        // The broadcast that would have updated this may have been dropped.
        .onAppear { manager.refresh() }
    }

    // MARK: Header and footer

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: JBudsSlotPresentation.earbudsSymbol)
                .font(.system(size: 22))
                .foregroundStyle(isConnected ? Color.white : Color.secondary)
            Text(state?.deviceName ?? "Earbuds")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Text(isConnected ? JBudsHUD.batteryText(state) : "Not connected")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error = manager.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if isConnected, let caseLevel = state?.batteryCase {
                    Text("Case \(caseLevel) %")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("More in J-Buds…") {
                    manager.showPanel()
                    onShowPanel()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var divider: some View {
        Color.white.opacity(0.12).frame(height: 1)
    }

    // MARK: Mode rows

    private func modeRow(_ mode: JBudsNoiseMode) -> some View {
        let isCurrent =
            isConnected && !isPending && !manager.externalPending && state?.mode == mode
        let isTarget = manager.pendingTarget == mode

        return Button {
            manager.select(mode)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: mode.symbolName)
                    .font(.system(size: badgeSize * 0.55))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.white)
                    .symbolEffect(.pulse, isActive: isTarget)
                    .frame(width: badgeSize, height: badgeSize)
                    .background(isCurrent ? Color.white : Color.white.opacity(0.22), in: Circle())
                Text(mode.label)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 10)
                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .contentShape(RoundedRectangle(cornerRadius: rowCornerRadius))
        }
        .buttonStyle(NoiseControlRowButtonStyle(cornerRadius: rowCornerRadius))
        .disabled(!isInteractive)
        .opacity(isInteractive || isTarget ? 1 : 0.4)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    // MARK: Type row

    private func typeRow(for mode: JBudsNoiseMode) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Type")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .leading)
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)],
                alignment: .leading, spacing: 6
            ) {
                switch mode {
                case .anc:
                    ForEach(JBudsAncType.allCases, id: \.self) { type in
                        chip(type.label, selected: state?.anc == type) {
                            manager.setAncType(type)
                        }
                    }
                case .ambient:
                    ForEach(JBudsTransparencyType.allCases, id: \.self) { type in
                        chip(type.label, selected: state?.transparency == type) {
                            manager.setTransparencyType(type)
                        }
                    }
                case .off:
                    EmptyView()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .disabled(!isInteractive)
        .opacity(isInteractive ? 1 : 0.4)
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.black : Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .background(
                    selected ? Color.white : Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Rounded hover and pressed highlight, the look of the Audio output picker's
/// rows (whose style is private to that file, so it is not shared).
private struct NoiseControlRowButtonStyle: ButtonStyle {
    let cornerRadius: CGFloat

    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        let fill: CGFloat = configuration.isPressed ? 0.18 : (isHovering ? 0.1 : 0)
        return configuration.label
            .background(Color.white.opacity(fill), in: RoundedRectangle(cornerRadius: cornerRadius))
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering }
            }
    }
}
