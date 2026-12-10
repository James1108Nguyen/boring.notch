//
//  JSpaceNotch.swift
//  boringNotch
//
//  JSpace's surfaces on the closed notch, and the System tab's place in the
//  tab bar:
//
//    • `JSpaceStatsLiveActivity` — the `.systemStats` live activity: CPU on
//      the left wing, RAM pressure or download speed on the right. It sits
//      last in the activity stack, so music and notifications keep the front
//      and the stats are a swipe away (or shown alone when nothing plays).
//    • `JSpaceAlertHUD` — helpers for the `.systemAlert` sneak peek drawn by
//      InlineOSD / SystemEventIndicatorModifier. The peek's `value` carries
//      the severity; the title and detail are read from
//      `JSpaceManager.shared.currentAlert`, since SneakPeekState has no room
//      for text.
//    • `JSpaceNotchTab` — when the "System" tab exists and which tabs show.
//

import AppKit
import Defaults
import SwiftUI

// MARK: - Tab bar

enum JSpaceNotchTab {
    // Built once: TabModel ids drive the tab bar's selection animation.
    static let systemTab = TabModel(label: "System", icon: "cpu", view: .system)

    static func isEnabled(integration: Bool, showTab: Bool) -> Bool {
        integration && showTab
    }

    /// The analyzer's tabs, plus System when enabled. With System on and the
    /// Shelf off, the Shelf tab is left out: the tab bar is only shown for
    /// System's sake then. With System off the list is exactly as before.
    static func tabs(
        analyzerStyle: NormalAnalyzerStyle, shelfEnabled: Bool, systemEnabled: Bool
    ) -> [TabModel] {
        let base = NormalAnalyzer.tabs(for: analyzerStyle)
        guard systemEnabled else { return base }
        let kept = shelfEnabled ? base : base.filter { $0.view != .shelf }
        return kept + [systemTab]
    }

    /// Whether the header shows the tab bar: as before, or because the System
    /// tab needs a way in.
    static func showsTabBar(stockCondition: Bool, systemEnabled: Bool) -> Bool {
        stockCondition || systemEnabled
    }

    /// The System page only exists while its tab does.
    static func effectivePage(_ page: NotchViews, systemEnabled: Bool) -> NotchViews {
        page == .system && !systemEnabled ? .home : page
    }
}

// MARK: - Alert sneak peek

enum JSpaceAlertHUD {
    /// Longer than a volume peek: there are two lines of text to read.
    static let duration: TimeInterval = 3.5

    private static let stockWingWidth: CGFloat = 100
    private static let maxWingWidth: CGFloat = 190

    static func value(for severity: JSpaceSeverity) -> CGFloat {
        switch severity {
        case .info: 0
        case .warning: 1
        case .critical: 2
        }
    }

    static func severity(forValue value: CGFloat) -> JSpaceSeverity {
        switch value {
        case 2: .critical
        case 1: .warning
        default: .info
        }
    }

    static func color(for severity: JSpaceSeverity) -> Color {
        switch severity {
        case .info: .cyan
        case .warning: .orange
        case .critical: .red
        }
    }

    static func symbol(for event: JSpaceEventMessage) -> String {
        switch event.kind {
        case "ramPressure": return "memorychip"
        case "diskLow": return "internaldrive"
        case "devPortStarted": return "play.circle"
        case "devPortStopped": return "stop.circle"
        case "speedtestDone": return "speedometer"
        case "actionDone": return "checkmark.circle"
        default:
            return event.severity == .info ? "info.circle" : "exclamationmark.triangle"
        }
    }

    static func title(_ alert: JSpaceEventMessage?) -> String {
        alert?.title ?? "JSpace"
    }

    static func detail(_ alert: JSpaceEventMessage?) -> String {
        alert?.detail ?? ""
    }

    /// Wing width for the inline OSD: wide enough for the title on the left
    /// and the detail on the right, within 100…190 pt. Both wings share one
    /// width so the notch stays centred.
    static func inlineWingWidth(for alert: JSpaceEventMessage?) -> CGFloat {
        let titleFont = NSFont.systemFont(
            ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .medium)
        let detailFont = NSFont.systemFont(
            ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize)
        let titleWidth = (title(alert) as NSString).size(withAttributes: [.font: titleFont]).width
        let detailWidth = (detail(alert) as NSString).size(withAttributes: [.font: detailFont])
            .width
        // Left: icon 20 + spacing 5 + text + 12 for InlineOSD's shrink + slack.
        let needed = max(20 + 5 + titleWidth, detailWidth + 4) + 12 + 2
        return min(max(ceil(needed), stockWingWidth), maxWingWidth)
    }
}

/// Inline wing width for any sneak-peek type: the alert's own, else J-Buds'
/// rule (which keeps 100 pt for every stock type).
enum SneakWingWidth {
    @MainActor
    static func inline(for type: SneakContentType) -> CGFloat {
        type == .systemAlert
            ? JSpaceAlertHUD.inlineWingWidth(for: JSpaceManager.shared.currentAlert)
            : JBudsHUD.inlineWingWidth(for: type)
    }
}

/// The alert's text for the OSD views, read from the manager.
struct JSpaceAlertTitle: View {
    var font: Font = .subheadline
    private let manager = JSpaceManager.shared

    var body: some View {
        Text(JSpaceAlertHUD.title(manager.currentAlert))
            .font(font)
            .fontWeight(.medium)
            .foregroundStyle(.white)
            .lineLimit(1)
            .allowsTightening(true)
    }
}

struct JSpaceAlertDetail: View {
    var font: Font = .caption
    private let manager = JSpaceManager.shared

    var body: some View {
        Text(JSpaceAlertHUD.detail(manager.currentAlert))
            .font(font)
            .foregroundStyle(.gray)
            .lineLimit(1)
            .allowsTightening(true)
            .multilineTextAlignment(.trailing)
    }
}

// MARK: - Stats layout

/// The closed notch shows what used to sit in the menu bar. Each number is a
/// small block; blocks are split over the two wings around the camera:
///
///   network ↑/↓ (two-row stack) on the left,
///   RAM pressure over free disk (two-row stack) on the right,
///   CPU (label over value) joins whichever side is lighter — with everything
///   on, RAM and SSD become two labelled columns so the wings stay balanced.
///
/// Both wings share the wider one's width so the centre stays over the camera.
enum JSpaceStatBlock: Equatable {
    case network, memoryAndDisk, cpu, gpu, ram, disk, power

    var width: CGFloat {
        switch self {
        case .network, .memoryAndDisk, .power: JSpaceIndicatorLayout.stackWidth
        case .cpu, .gpu, .ram, .disk: JSpaceIndicatorLayout.columnWidth
        }
    }
}

enum JSpaceIndicatorLayout {
    /// A two-row stack: 9 pt glyph, 2 pt, up to five 9.5 pt monospaced characters.
    static let stackWidth: CGFloat = 42
    /// A label-over-value column ("CPU" / "100%").
    static let columnWidth: CGFloat = 28
    static let columnGap: CGFloat = 6

    /// Blocks for the left and right wings of the closed notch: network on
    /// the left, RAM / disk on the right, then power, CPU and GPU each join
    /// the lighter wing on its outer edge. When the left still ends up much
    /// heavier, the RAM / disk stack splits into two labelled columns.
    static func wings(_ m: JSpaceMetrics) -> (left: [JSpaceStatBlock], right: [JSpaceStatBlock]) {
        var left: [JSpaceStatBlock] = m.network ? [.network] : []
        var right: [JSpaceStatBlock]
        switch (m.ram, m.disk) {
        case (true, true): right = [.memoryAndDisk]
        case (true, false): right = [.ram]
        case (false, true): right = [.disk]
        case (false, false): right = []
        }
        let extras: [JSpaceStatBlock] = [m.power ? .power : nil, m.cpu ? .cpu : nil, m.gpu ? .gpu : nil]
            .compactMap { $0 }
        for block in extras {
            if width(of: left) <= width(of: right) { left.insert(block, at: 0) } else { right.append(block) }
        }
        if let i = right.firstIndex(of: .memoryAndDisk),
           width(of: left) - width(of: right) >= 2 * columnWidth + columnGap - stackWidth {
            right.replaceSubrange(i...i, with: [.ram, .disk])
        }
        return (left, right)
    }

    // MARK: User arrangement (closed notch)

    /// The closed notch's wings: the user's arrangement, or the automatic
    /// layout when there is none. Unticked numbers are skipped; RAM and SSD
    /// side by side become the two-row stack, apart they are two columns.
    /// An arrangement too wide for the window (`fits` is false) falls back to
    /// the automatic layout rather than clip numbers at the panel's edges.
    static func closedWings(_ m: JSpaceMetrics, _ a: JSpaceArrangement?, maxWingWidth: CGFloat = .infinity)
        -> (left: [JSpaceStatBlock], right: [JSpaceStatBlock])
    {
        guard let a, fits(m, a, maxWingWidth: maxWingWidth) else { return wings(m) }
        return arranged(m, a)
    }

    /// Both wings share the wider one's width so the centre stays over the camera.
    static func closedWingWidth(_ m: JSpaceMetrics, _ a: JSpaceArrangement?, maxWingWidth: CGFloat = .infinity)
        -> CGFloat
    {
        let w = closedWings(m, a, maxWingWidth: maxWingWidth)
        return max(width(of: w.left), width(of: w.right))
    }

    /// Whether the arrangement's wider wing fits `maxWingWidth`.
    static func fits(_ m: JSpaceMetrics, _ a: JSpaceArrangement, maxWingWidth: CGFloat) -> Bool {
        let w = arranged(m, a)
        return max(width(of: w.left), width(of: w.right)) <= maxWingWidth
    }

    /// The widest a closed wing may be: the closed notch (centre + two wings
    /// with their 2 pt insets + the chin's 20 pt) must fit the window.
    static func maxClosedWingWidth(centerWidth: CGFloat) -> CGFloat {
        (windowSize.width - 20 - centerWidth) / 2 - 2
    }

    private static func arranged(_ m: JSpaceMetrics, _ a: JSpaceArrangement)
        -> (left: [JSpaceStatBlock], right: [JSpaceStatBlock])
    {
        (blocks(a.items(on: .left), m), blocks(a.items(on: .right), m))
    }

    /// Freezes a layout (the automatic one) into an arrangement.
    static func arrangement(from wings: (left: [JSpaceStatBlock], right: [JSpaceStatBlock])) -> JSpaceArrangement {
        JSpaceArrangement(left: wings.left.flatMap(items(in:)), right: wings.right.flatMap(items(in:)))
    }

    /// The items a block draws.
    static func items(in block: JSpaceStatBlock) -> [JSpaceItem] {
        switch block {
        case .network: [.network]
        case .memoryAndDisk: [.ram, .disk]
        case .ram: [.ram]
        case .disk: [.disk]
        case .cpu: [.cpu]
        case .gpu: [.gpu]
        case .power: [.power]
        }
    }

    /// The block one item draws on its own.
    static func block(for item: JSpaceItem) -> JSpaceStatBlock {
        switch item {
        case .network: .network
        case .ram: .ram
        case .disk: .disk
        case .cpu: .cpu
        case .gpu: .gpu
        case .power: .power
        }
    }

    static func isOn(_ item: JSpaceItem, _ m: JSpaceMetrics) -> Bool {
        switch item {
        case .network: m.network
        case .ram: m.ram
        case .disk: m.disk
        case .cpu: m.cpu
        case .gpu: m.gpu
        case .power: m.power
        }
    }

    private static func blocks(_ items: [JSpaceItem], _ m: JSpaceMetrics) -> [JSpaceStatBlock] {
        var out: [JSpaceStatBlock] = []
        for item in items where isOn(item, m) {
            let b = block(for: item)
            if (b == .disk && out.last == .ram) || (b == .ram && out.last == .disk) {
                out[out.count - 1] = .memoryAndDisk
            } else {
                out.append(b)
            }
        }
        return out
    }

    /// Blocks for the open notch's header, split around the camera like the
    /// closed notch: compute and network on the left (ending at the camera),
    /// memory / disk and power on the right (starting at it). One row each
    /// side would not fit — it pushed the numbers under the camera.
    static func headerSides(_ m: JSpaceMetrics) -> (left: [JSpaceStatBlock], right: [JSpaceStatBlock]) {
        var left: [JSpaceStatBlock] = []
        if m.cpu { left.append(.cpu) }
        if m.gpu { left.append(.gpu) }
        if m.network { left.append(.network) }
        var right: [JSpaceStatBlock] = []
        switch (m.ram, m.disk) {
        case (true, true): right.append(.memoryAndDisk)
        case (true, false): right.append(.ram)
        case (false, true): right.append(.disk)
        case (false, false): break
        }
        if m.power { right.append(.power) }
        return (left, right)
    }

    /// Least important first: what a crowded header side gives up.
    private static let dropOrder: [JSpaceStatBlock] = [.gpu, .power, .cpu, .disk, .ram, .memoryAndDisk, .network]

    /// `blocks`, then the same with one fewer block each step (least important
    /// first), down to none — the header shows the first that fits its side.
    static func headerFallbacks(_ blocks: [JSpaceStatBlock]) -> [[JSpaceStatBlock]] {
        var steps = [blocks]
        var current = blocks
        for block in dropOrder where current.contains(block) {
            current.removeAll { $0 == block }
            steps.append(current)
        }
        return steps
    }

    /// Horizontal padding inside a header pill.
    static let headerPillPadding: CGFloat = 5
    /// Gap between blocks in a header pill — tighter than the closed notch's,
    /// so CPU, GPU and network fit beside two tabs.
    static let headerGap: CGFloat = 3
    /// Tab padding while the numbers share the left wing with the tabs (stock 15).
    static let headerTabPadding: CGFloat = 10

    /// A header pill's width, padding included.
    static func headerPillWidth(_ blocks: [JSpaceStatBlock]) -> CGFloat {
        guard !blocks.isEmpty else { return 0 }
        return blocks.map(\.width).reduce(0, +) + CGFloat(blocks.count - 1) * headerGap + 2 * headerPillPadding
    }

    static func width(of blocks: [JSpaceStatBlock]) -> CGFloat {
        guard !blocks.isEmpty else { return 0 }
        return blocks.map(\.width).reduce(0, +) + CGFloat(blocks.count - 1) * columnGap
    }

    /// The width of each closed-notch wing.
    static func wingWidth(_ m: JSpaceMetrics) -> CGFloat {
        let w = wings(m)
        return max(width(of: w.left), width(of: w.right))
    }

    /// Whether the `.systemStats` activity is in the stack.
    static func isVisible(enabled: Bool, connected: Bool, hasState: Bool, metrics: JSpaceMetrics = .init()) -> Bool {
        enabled && connected && hasState && !metrics.isEmpty
    }
}

/// Draws the blocks both surfaces use.
enum JSpaceStatPieces {
    static let valueFont = Font.system(size: 9.5, weight: .semibold, design: .monospaced)
    static let neutral = Color.white.opacity(0.85)

    @ViewBuilder
    static func block(_ block: JSpaceStatBlock, _ state: JSpaceState?) -> some View {
        switch block {
        case .network:
            VStack(alignment: .leading, spacing: 0) {
                row(symbol: "arrow.up", text: JSpaceFormat.speed(state?.netUpBps), tint: neutral.opacity(0.75))
                row(symbol: "arrow.down", text: JSpaceFormat.speed(state?.netDownBps), tint: neutral)
            }
            .frame(width: block.width, alignment: .leading)
        case .memoryAndDisk:
            VStack(alignment: .leading, spacing: 0) {
                row(symbol: "memorychip", text: JSpaceFormat.percent(state?.ramPressure), tint: ramTint(state))
                row(symbol: "internaldrive", text: JSpaceFormat.compactGB(state?.diskFreeGB), tint: diskTint(state))
            }
            .frame(width: block.width, alignment: .leading)
        case .cpu:
            column(label: "CPU", value: JSpaceFormat.percent(state?.cpu), tint: JSpaceStatPieces.tint(.cpu, state?.cpu))
        case .gpu:
            column(label: "GPU", value: JSpaceFormat.percent(state?.gpu), tint: JSpaceStatPieces.tint(.gpu, state?.gpu))
        case .power:
            let p = state?.power
            VStack(alignment: .leading, spacing: 0) {
                row(symbol: powerSymbol(p), text: JSpaceFormat.watts(p?.mainW), tint: powerTint)
                row(symbol: "battery.50percent", text: JSpaceFormat.watts(p?.batteryW, signed: true),
                    tint: batteryTint(p))
            }
            .frame(width: block.width, alignment: .leading)
        case .ram:
            column(label: "RAM", value: JSpaceFormat.percent(state?.ramPressure), tint: ramTint(state))
        case .disk:
            column(label: "SSD", value: JSpaceFormat.compactGB(state?.diskFreeGB), tint: diskTint(state))
        }
    }

    static func blocks(
        _ blocks: [JSpaceStatBlock], _ state: JSpaceState?, gap: CGFloat = JSpaceIndicatorLayout.columnGap
    ) -> some View {
        HStack(spacing: gap) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in block(b, state) }
        }
    }

    /// Plugged in: what the charger gives. On battery: what the Mac draws.
    static func powerSymbol(_ p: JSpacePower?) -> String {
        p?.external == false ? "laptopcomputer" : "bolt.fill"
    }

    /// A number's colour under the user's warning-colour settings.
    static func tint(_ metric: JSpaceColorMetric, _ value: Double?) -> Color {
        JSpaceColorSettings.current.tint(metric, value)
    }

    /// Yellow, unless power / battery colours are off.
    static var powerTint: Color {
        JSpaceColorSettings.current.showsPowerColors ? .yellow.opacity(0.9) : neutral
    }

    /// Green while charging, orange while draining, neutral when held or
    /// when power / battery colours are off.
    static func batteryTint(_ p: JSpacePower?) -> Color {
        guard JSpaceColorSettings.current.showsPowerColors, let w = p?.batteryW else { return neutral }
        if w > 0.05 { return .green }
        if w < -0.05 { return .orange }
        return neutral
    }

    private static func ramTint(_ state: JSpaceState?) -> Color {
        tint(.ram, state?.ramPressure)
    }

    private static func diskTint(_ state: JSpaceState?) -> Color {
        tint(.disk, state?.diskUsedFraction)
    }

    /// One line of a two-row stack: glyph + value.
    private static func row(symbol: String, text: String, tint: Color) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 7.5, weight: .bold))
                .frame(width: 9)
            Text(text)
                .font(valueFont)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(.numericText())
        }
        .foregroundStyle(tint)
        .animation(.smooth(duration: 0.3), value: text)
    }

    /// Label over value.
    private static func column(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .center, spacing: 0) {
            Text(label)
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(.gray)
            Text(value)
                .font(valueFont)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(.numericText())
                .animation(.smooth(duration: 0.3), value: value)
        }
        .frame(width: JSpaceIndicatorLayout.columnWidth)
    }

    static func accessibilityText(_ state: JSpaceState?, metrics m: JSpaceMetrics) -> String {
        var parts: [String] = []
        if m.cpu { parts.append("CPU \(JSpaceFormat.percent(state?.cpu))") }
        if m.gpu { parts.append("GPU \(JSpaceFormat.percent(state?.gpu))") }
        if m.power, let p = state?.power {
            parts.append(p.external ? "charger \(JSpaceFormat.watts(p.inW))" : "using \(JSpaceFormat.watts(p.loadW))")
            parts.append("battery \(JSpaceFormat.watts(p.batteryW, signed: true))")
        }
        if m.network {
            parts.append("upload \(JSpaceFormat.speed(state?.netUpBps))/s")
            parts.append("download \(JSpaceFormat.speed(state?.netDownBps))/s")
        }
        if m.ram { parts.append("RAM pressure \(JSpaceFormat.percent(state?.ramPressure))") }
        if m.disk { parts.append("\(JSpaceFormat.gb(state?.diskFreeGB)) free") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Closed notch

struct JSpaceStatsLiveActivity: View {
    /// The closed notch's height, as the music activity uses it.
    let height: CGFloat
    /// The black centre over the camera cutout.
    let centerWidth: CGFloat

    @Default(.jspaceClosedMetrics) private var metrics
    @Default(.jspaceClosedArrangement) private var arrangement
    /// Read by the drawing code; observed so a change repaints at once.
    @Default(.jspaceColors) private var colors
    private let manager = JSpaceManager.shared

    var body: some View {
        let state = manager.state
        let maxWing = JSpaceIndicatorLayout.maxClosedWingWidth(centerWidth: centerWidth)
        let wings = JSpaceIndicatorLayout.closedWings(metrics, arrangement, maxWingWidth: maxWing)
        let wing = JSpaceIndicatorLayout.closedWingWidth(metrics, arrangement, maxWingWidth: maxWing)
        HStack(spacing: 0) {
            JSpaceStatPieces.blocks(wings.left, state)
                .frame(width: wing, alignment: .leading)
                .padding(.leading, 2)

            Rectangle()
                .fill(.black)
                .frame(width: centerWidth)

            JSpaceStatPieces.blocks(wings.right, state)
                .frame(width: wing, alignment: .trailing)
                .padding(.trailing, 2)
        }
        .frame(height: height)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(JSpaceStatPieces.accessibilityText(state, metrics: metrics))
    }
}

// MARK: - Open-notch header

enum JSpaceHeaderStatsRule {
    /// Shown in the open notch's header while connected, unless the System
    /// tab (which has the full gauges) is on screen.
    static func isVisible(
        integration: Bool, enabled: Bool, connected: Bool, hasState: Bool, onSystemPage: Bool,
        metrics: JSpaceMetrics = .init()
    ) -> Bool {
        integration && enabled && connected && hasState && !onSystemPage && !metrics.isEmpty
    }
}

/// One side's share of the chosen numbers in the open notch's header, hugging
/// the camera. It takes whatever width its side has left and drops the least
/// important blocks rather than overflow under the camera.
/// A click opens the System tab when it exists.
struct JSpaceHeaderStats: View {
    enum Side { case left, right }
    let side: Side

    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @Default(.jspaceIntegration) private var integration
    @Default(.jspaceShowInHeader) private var enabled
    @Default(.jspaceOpenMetrics) private var metrics
    @Default(.jspaceShowTab) private var showTab
    /// Read by the drawing code; observed so a change repaints at once.
    @Default(.jspaceColors) private var colors
    private let manager = JSpaceManager.shared

    var body: some View {
        let state = manager.state
        if JSpaceHeaderStatsRule.isVisible(
            integration: integration, enabled: enabled, connected: manager.isConnected,
            hasState: state != nil, onSystemPage: coordinator.currentView == .system,
            metrics: metrics)
        {
            let sides = JSpaceIndicatorLayout.headerSides(metrics)
            let blocks = side == .left ? sides.left : sides.right
            ViewThatFits(in: .horizontal) {
                ForEach(Array(JSpaceIndicatorLayout.headerFallbacks(blocks).enumerated()), id: \.offset) { _, set in
                    pill(set, state)
                }
            }
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func pill(_ blocks: [JSpaceStatBlock], _ state: JSpaceState?) -> some View {
        if blocks.isEmpty {
            Color.clear.frame(width: 0, height: 0)
        } else {
            Button {
                guard JSpaceNotchTab.isEnabled(integration: integration, showTab: showTab) else { return }
                withAnimation(.smooth) { coordinator.currentView = .system }
            } label: {
                JSpaceStatPieces.blocks(blocks, state, gap: JSpaceIndicatorLayout.headerGap)
                    .padding(.horizontal, JSpaceIndicatorLayout.headerPillPadding)
                    .frame(height: 30)
                    .background(Capsule().fill(Color.white.opacity(0.06)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("JSpace — open the System tab")
            .accessibilityLabel(JSpaceStatPieces.accessibilityText(state, metrics: metrics))
        }
    }
}

// MARK: - Compact open notch

/// Compact mode has no header (BoringHeader is skipped so the panel stays
/// narrow), so the open-notch numbers get their own one-line row under the
/// player instead. Same setting and metric choice as the header.
struct JSpaceCompactStatsRow: View {
    @Default(.jspaceIntegration) private var integration
    @Default(.jspaceShowInHeader) private var enabled
    @Default(.jspaceOpenMetrics) private var metrics
    /// Read by the drawing code; observed so a change repaints at once.
    @Default(.jspaceColors) private var colors
    private let manager = JSpaceManager.shared

    var body: some View {
        let state = manager.state
        if JSpaceHeaderStatsRule.isVisible(
            integration: integration, enabled: enabled, connected: manager.isConnected,
            hasState: state != nil, onSystemPage: false, metrics: metrics)
        {
            // The row lives inside the compact player's 12 pt side padding.
            let rows = JSpaceIndicatorLayout.compactRows(
                JSpaceIndicatorLayout.compactItems(metrics), width: compactOpenContentWidth - 24)
            VStack(spacing: 2) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, items in
                    HStack(spacing: JSpaceIndicatorLayout.compactItemGap) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            // A fixed slot per item, sized for its widest value, so
                            // the row neither jitters nor re-wraps as numbers change.
                            inline(item, state)
                                .frame(width: item.width, alignment: .leading)
                        }
                    }
                    .frame(height: 18)
                }
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .top) {
                Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(JSpaceStatPieces.accessibilityText(state, metrics: metrics))
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func inline(_ item: JSpaceCompactItem, _ state: JSpaceState?) -> some View {
        switch item {
        case .cpu:
            pair("cpu", JSpaceFormat.percent(state?.cpu), JSpaceStatPieces.tint(.cpu, state?.cpu))
        case .gpu:
            pair("square.stack.3d.up", JSpaceFormat.percent(state?.gpu), JSpaceStatPieces.tint(.gpu, state?.gpu))
        case .powerMain:
            pair(JSpaceStatPieces.powerSymbol(state?.power), JSpaceFormat.watts(state?.power?.mainW),
                 JSpaceStatPieces.powerTint)
        case .battery:
            pair("battery.50percent", JSpaceFormat.watts(state?.power?.batteryW, signed: true),
                 JSpaceStatPieces.batteryTint(state?.power))
        case .up:
            pair("arrow.up", JSpaceFormat.speed(state?.netUpBps), JSpaceStatPieces.neutral.opacity(0.75))
        case .down:
            pair("arrow.down", JSpaceFormat.speed(state?.netDownBps), JSpaceStatPieces.neutral)
        case .ram:
            pair("memorychip", JSpaceFormat.percent(state?.ramPressure),
                 JSpaceStatPieces.tint(.ram, state?.ramPressure))
        case .disk:
            pair("internaldrive", JSpaceFormat.compactGB(state?.diskFreeGB),
                 JSpaceStatPieces.tint(.disk, state?.diskUsedFraction))
        }
    }

    private func pair(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        HStack(spacing: JSpaceCompactItem.iconGap) {
            // Every glyph in the same box: wide ones (battery, laptop) would
            // otherwise push the value out of its slot.
            Image(systemName: symbol)
                .resizable()
                .fontWeight(.bold)
                .scaledToFit()
                .frame(width: JSpaceCompactItem.iconWidth, height: 9)
            Text(text)
                .font(.system(size: JSpaceCompactItem.fontSize, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .contentTransition(.numericText())
        }
        .foregroundStyle(tint)
        .animation(.smooth(duration: 0.3), value: text)
    }
}

enum JSpaceCompactItem: Equatable {
    case cpu, gpu, up, down, ram, disk, powerMain, battery

    static let iconWidth: CGFloat = 12
    static let iconGap: CGFloat = 3
    static let fontSize: CGFloat = 10
    /// SF Mono's advance is 0.6 em.
    static let charWidth: CGFloat = fontSize * 0.6

    /// Slot width: glyph box + gap + the widest value: five characters for
    /// speeds / watts ("12.3M", "−3.2W"), four for percentages and sizes
    /// ("100%", "999G").
    var width: CGFloat {
        let chars: CGFloat
        switch self {
        case .up, .down, .powerMain, .battery: chars = 5
        case .cpu, .gpu, .ram, .disk: chars = 4
        }
        return (Self.iconWidth + Self.iconGap + chars * Self.charWidth).rounded(.up)
    }
}

extension JSpaceIndicatorLayout {
    static let compactItemGap: CGFloat = 7

    /// Items go on one line when their slots fit the panel, else on two
    /// lines split where the widths balance best.
    static func compactRows(_ items: [JSpaceCompactItem], width: CGFloat) -> [[JSpaceCompactItem]] {
        guard !items.isEmpty else { return [] }
        if lineWidth(items) <= width { return [items] }
        var best = 1
        var bestDiff = CGFloat.infinity
        for split in 1..<items.count {
            let diff = abs(lineWidth(Array(items[..<split])) - lineWidth(Array(items[split...])))
            if diff < bestDiff { bestDiff = diff; best = split }
        }
        return [Array(items[..<best]), Array(items[best...])]
    }

    static func lineWidth(_ items: [JSpaceCompactItem]) -> CGFloat {
        guard !items.isEmpty else { return 0 }
        return items.map(\.width).reduce(0, +) + CGFloat(items.count - 1) * compactItemGap
    }

    /// The compact row, left to right.
    static func compactItems(_ m: JSpaceMetrics) -> [JSpaceCompactItem] {
        var items: [JSpaceCompactItem] = []
        if m.cpu { items.append(.cpu) }
        if m.gpu { items.append(.gpu) }
        if m.network { items += [.up, .down] }
        if m.ram { items.append(.ram) }
        if m.disk { items.append(.disk) }
        if m.power { items += [.powerMain, .battery] }
        return items
    }
}
