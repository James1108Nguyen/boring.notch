//
//  JSpaceInboxTests.swift
//  boringNotchTests
//
//  The inbox (state, replies, staleness), the kill confirm gate, the value
//  formatting and the tab / alert helpers: everything pure in the JSpace
//  bridge.
//

import XCTest

@testable import boringNotch

final class JSpaceInboxTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func broadcast(cpu: Double) -> JSpaceStateMessage {
        JSpaceStateMessage(v: 1, state: JSpaceState(cpu: cpu))
    }

    func testBroadcastAppliesStateAndIsFreshFor25Seconds() {
        var inbox = JSpaceInbox()
        XCTAssertFalse(inbox.isFresh(now: t0))
        XCTAssertNil(inbox.staleDate)

        XCTAssertEqual(inbox.accept(broadcast(cpu: 10), ownRequestIDs: [], now: t0), .updated)
        XCTAssertEqual(inbox.state?.cpu, 10)
        XCTAssertTrue(inbox.isFresh(now: t0))
        XCTAssertTrue(inbox.isFresh(now: t0.addingTimeInterval(24.9)))
        XCTAssertFalse(inbox.isFresh(now: t0.addingTimeInterval(25)))
        XCTAssertEqual(inbox.staleDate, t0.addingTimeInterval(25))

        // A new state renews it.
        _ = inbox.accept(broadcast(cpu: 20), ownRequestIDs: [], now: t0.addingTimeInterval(20))
        XCTAssertTrue(inbox.isFresh(now: t0.addingTimeInterval(40)))
        XCTAssertEqual(inbox.state?.cpu, 20)
    }

    func testOwnReplyReportsItsErrorOrSuccess() {
        var inbox = JSpaceInbox()
        let failed = JSpaceStateMessage(
            v: 1, uuid: "A", error: "protected", errorMessage: "Không được phép",
            state: JSpaceState(cpu: 5))
        XCTAssertEqual(
            inbox.accept(failed, ownRequestIDs: ["A"], now: t0),
            .reply(uuid: "A", error: "Không được phép"))
        XCTAssertEqual(inbox.state?.cpu, 5, "the reply's state still counts")

        let ok = JSpaceStateMessage(v: 1, uuid: "B", state: JSpaceState(cpu: 6))
        XCTAssertEqual(inbox.accept(ok, ownRequestIDs: ["B"], now: t0), .reply(uuid: "B", error: nil))

        let stateless = JSpaceStateMessage(v: 1, uuid: "C", error: "failed")
        XCTAssertEqual(
            inbox.accept(stateless, ownRequestIDs: ["C"], now: t0.addingTimeInterval(30)),
            .reply(uuid: "C", error: "Thao tác thất bại"))
        XCTAssertFalse(
            inbox.isFresh(now: t0.addingTimeInterval(30)), "a reply without state does not refresh")
    }

    func testForeignReplyAppliesStateButNotItsError() {
        var inbox = JSpaceInbox()
        let foreign = JSpaceStateMessage(
            v: 1, uuid: "other", error: "protected", state: JSpaceState(cpu: 7))
        XCTAssertEqual(inbox.accept(foreign, ownRequestIDs: ["mine"], now: t0), .updated)
        XCTAssertEqual(inbox.state?.cpu, 7)
        XCTAssertEqual(
            inbox.accept(JSpaceStateMessage(v: 1, uuid: "other", error: "failed"), ownRequestIDs: [], now: t0),
            .ignored)
    }

    func testResetForgetsButKeepsStaleAfter() {
        var inbox = JSpaceInbox(staleAfter: 5)
        _ = inbox.accept(broadcast(cpu: 1), ownRequestIDs: [], now: t0)
        XCTAssertFalse(inbox.isFresh(now: t0.addingTimeInterval(5)))
        inbox.reset()
        XCTAssertNil(inbox.state)
        XCTAssertFalse(inbox.isFresh(now: t0))
        XCTAssertEqual(inbox.staleAfter, 5)
    }

    // MARK: Confirm gate

    func testConfirmGateNeedsTwoTapsWithinThreeSeconds() {
        var gate = JSpaceConfirmGate()
        XCTAssertFalse(gate.tap("p1", now: t0), "first tap arms")
        XCTAssertTrue(gate.isArmed("p1", now: t0.addingTimeInterval(1)))
        XCTAssertFalse(gate.isArmed("p2", now: t0))
        XCTAssertTrue(gate.tap("p1", now: t0.addingTimeInterval(2.9)), "second tap fires")
        XCTAssertNil(gate.armed, "firing disarms")

        XCTAssertFalse(gate.tap("p1", now: t0))
        XCTAssertFalse(gate.isArmed("p1", now: t0.addingTimeInterval(3)))
        XCTAssertFalse(gate.tap("p1", now: t0.addingTimeInterval(3.5)), "too late: re-arms")
        XCTAssertTrue(gate.tap("p1", now: t0.addingTimeInterval(4)))
    }

    func testConfirmGateArmingAnotherTargetMovesTheArm() {
        var gate = JSpaceConfirmGate()
        XCTAssertFalse(gate.tap("p1", now: t0))
        XCTAssertFalse(gate.tap("p2", now: t0.addingTimeInterval(1)))
        XCTAssertFalse(gate.isArmed("p1", now: t0.addingTimeInterval(1)))
        XCTAssertFalse(gate.tap("p1", now: t0.addingTimeInterval(1.5)), "p1 has to start over")
        gate.disarm()
        XCTAssertNil(gate.armed)
    }

    // MARK: Formatting

    func testPercent() {
        XCTAssertEqual(JSpaceFormat.percent(23.5), "24%")
        XCTAssertEqual(JSpaceFormat.percent(0), "0%")
        XCTAssertEqual(JSpaceFormat.percent(-3), "0%")
        XCTAssertEqual(JSpaceFormat.percent(1200), "999%")
        XCTAssertEqual(JSpaceFormat.percent(nil), "—")
        XCTAssertEqual(JSpaceFormat.percent(.nan), "—")
    }

    func testSpeedStaysCompact() {
        XCTAssertEqual(JSpaceFormat.speed(0), "0B")
        XCTAssertEqual(JSpaceFormat.speed(512), "512B")
        XCTAssertEqual(JSpaceFormat.speed(10240), "10K")
        XCTAssertEqual(JSpaceFormat.speed(1500), "1.5K")
        XCTAssertEqual(JSpaceFormat.speed(524288), "524K")
        XCTAssertEqual(JSpaceFormat.speed(1_234_567), "1.2M")
        XCTAssertEqual(JSpaceFormat.speed(34_000_000), "34M")
        XCTAssertEqual(JSpaceFormat.speed(1_100_000_000), "1.1G")
        XCTAssertEqual(JSpaceFormat.speed(9_999), "10K")
        XCTAssertEqual(JSpaceFormat.speed(999_999), "1.0M", "never 1000K")
        XCTAssertEqual(JSpaceFormat.speed(nil), "—")
        XCTAssertEqual(JSpaceFormat.speed(-1), "—")
        for value in [0.0, 999, 9_999, 99_999, 999_999, 9_999_999, 999_999_999, 9e9] {
            XCTAssertLessThanOrEqual(JSpaceFormat.speed(value).count, 5, "\(value)")
        }
    }

    func testSizes() {
        XCTAssertEqual(JSpaceFormat.gbPair(used: 11.2, total: 16), "11.2/16 GB")
        XCTAssertEqual(JSpaceFormat.gbPair(used: nil, total: 16), "—")
        XCTAssertEqual(JSpaceFormat.gb(120.4), "120 GB")
        XCTAssertEqual(JSpaceFormat.gb(15.25), "15.3 GB")
        XCTAssertEqual(JSpaceFormat.megabytes(2140), "2.1 GB")
        XCTAssertEqual(JSpaceFormat.megabytes(812), "812 MB")
    }

    func testLoadLevels() {
        XCTAssertEqual(JSpaceLoadLevel.cpu(nil), .normal)
        XCTAssertEqual(JSpaceLoadLevel.cpu(49.9), .normal)
        XCTAssertEqual(JSpaceLoadLevel.cpu(50), .elevated)
        XCTAssertEqual(JSpaceLoadLevel.cpu(80), .high)
        XCTAssertEqual(JSpaceLoadLevel.pressure(59), .normal)
        XCTAssertEqual(JSpaceLoadLevel.pressure(60), .elevated)
        XCTAssertEqual(JSpaceLoadLevel.pressure(86), .high)
        XCTAssertEqual(JSpaceLoadLevel.diskUsed(0.5), .normal)
        XCTAssertEqual(JSpaceLoadLevel.diskUsed(0.9), .elevated)
        XCTAssertEqual(JSpaceLoadLevel.diskUsed(0.95), .high)
    }

    // MARK: Tabs, indicators, alert HUD

    func testSystemTabOnlyWhenEnabled() {
        let views = { (style: NormalAnalyzerStyle, shelf: Bool, system: Bool) in
            JSpaceNotchTab.tabs(analyzerStyle: style, shelfEnabled: shelf, systemEnabled: system)
                .map(\.view)
        }
        XCTAssertEqual(views(.belowPlayer, true, false), [.home, .shelf])
        XCTAssertEqual(views(.tab, false, false), [.home, .shelf, .analyzer], "unchanged when off")
        XCTAssertEqual(views(.belowPlayer, true, true), [.home, .shelf, .system])
        XCTAssertEqual(views(.tab, true, true), [.home, .shelf, .analyzer, .system])
        XCTAssertEqual(views(.off, false, true), [.home, .system], "no Shelf tab without the Shelf")

        // Stable ids: the tab bar's selection animation depends on them.
        let first = JSpaceNotchTab.tabs(analyzerStyle: .tab, shelfEnabled: true, systemEnabled: true)
        let second = JSpaceNotchTab.tabs(analyzerStyle: .tab, shelfEnabled: true, systemEnabled: true)
        XCTAssertEqual(first.map(\.id), second.map(\.id))

        XCTAssertTrue(JSpaceNotchTab.isEnabled(integration: true, showTab: true))
        XCTAssertFalse(JSpaceNotchTab.isEnabled(integration: false, showTab: true))
        XCTAssertFalse(JSpaceNotchTab.isEnabled(integration: true, showTab: false))
        XCTAssertEqual(JSpaceNotchTab.effectivePage(.system, systemEnabled: false), .home)
        XCTAssertEqual(JSpaceNotchTab.effectivePage(.system, systemEnabled: true), .system)
        XCTAssertEqual(JSpaceNotchTab.effectivePage(.shelf, systemEnabled: false), .shelf)
        XCTAssertTrue(JSpaceNotchTab.showsTabBar(stockCondition: false, systemEnabled: true))
        XCTAssertFalse(JSpaceNotchTab.showsTabBar(stockCondition: false, systemEnabled: false))
    }

    func testCompactGBFitsFourCharacters() {
        XCTAssertEqual(JSpaceFormat.compactGB(8.47), "8.5G")
        XCTAssertEqual(JSpaceFormat.compactGB(9.96), "10G")
        XCTAssertEqual(JSpaceFormat.compactGB(120.4), "120G")
        XCTAssertEqual(JSpaceFormat.compactGB(999.4), "999G")
        XCTAssertEqual(JSpaceFormat.compactGB(999.6), "1.0T")
        XCTAssertEqual(JSpaceFormat.compactGB(1234), "1.2T")
        XCTAssertEqual(JSpaceFormat.compactGB(nil), "—")
        XCTAssertEqual(JSpaceFormat.compactGB(-1), "—")
    }

    func testDefaultWingsAreNetworkLeftMemoryDiskRight() {
        let w = JSpaceIndicatorLayout.wings(JSpaceMetrics())
        XCTAssertEqual(w.left, [.network])
        XCTAssertEqual(w.right, [.memoryAndDisk])
        XCTAssertEqual(JSpaceIndicatorLayout.wingWidth(JSpaceMetrics()), JSpaceIndicatorLayout.stackWidth)
    }

    func testCPUWithEverythingBalancesWings() {
        var m = JSpaceMetrics(); m.cpu = true
        let w = JSpaceIndicatorLayout.wings(m)
        XCTAssertEqual(w.left, [.cpu, .network])
        XCTAssertEqual(w.right, [.ram, .disk])
        XCTAssertLessThanOrEqual(JSpaceIndicatorLayout.width(of: w.right), JSpaceIndicatorLayout.wingWidth(m))
    }

    func testCPUJoinsTheLighterWing() {
        var m = JSpaceMetrics(); m.network = false; m.cpu = true
        let w = JSpaceIndicatorLayout.wings(m)
        XCTAssertEqual(w.left, [.cpu])
        XCTAssertEqual(w.right, [.memoryAndDisk])

        var single = JSpaceMetrics(); single.ram = false; single.cpu = true
        let s = JSpaceIndicatorLayout.wings(single)
        XCTAssertEqual(s.left, [.network])
        XCTAssertEqual(s.right, [.disk, .cpu])
    }

    func testHeaderSidesSplitAroundTheCamera() {
        let d = JSpaceIndicatorLayout.headerSides(JSpaceMetrics())
        XCTAssertEqual(d.left, [.network])
        XCTAssertEqual(d.right, [.memoryAndDisk])

        let all = JSpaceIndicatorLayout.headerSides(JSpaceMetrics(cpu: true, gpu: true, power: true))
        // Left blocks end at the camera, right blocks start at it.
        XCTAssertEqual(all.left, [.cpu, .gpu, .network])
        XCTAssertEqual(all.right, [.memoryAndDisk, .power])

        var m = JSpaceMetrics(); m.disk = false; m.cpu = true
        let s = JSpaceIndicatorLayout.headerSides(m)
        XCTAssertEqual(s.left, [.cpu, .network])
        XCTAssertEqual(s.right, [.ram])
    }

    func testHeaderFallbacksDropLeastImportantFirst() {
        XCTAssertEqual(
            JSpaceIndicatorLayout.headerFallbacks([.cpu, .gpu, .network]),
            [[.cpu, .gpu, .network], [.cpu, .network], [.network], []])
        XCTAssertEqual(
            JSpaceIndicatorLayout.headerFallbacks([.memoryAndDisk, .power]),
            [[.memoryAndDisk, .power], [.memoryAndDisk], []])
        XCTAssertEqual(JSpaceIndicatorLayout.headerFallbacks([]), [[]])
    }

    func testEverythingFitsBesideTheCameraOnA14InchNotch() {
        // 640 pt panel minus 19 + 12 pt padding a side, 164 pt notch shape
        // (160 pt camera + 4): each wing ≈ 207 pt.
        let wing = (openNotchSize.width - 2 * (cornerRadiusInsets.opened.top + 12) - 164) / 2
        let all = JSpaceIndicatorLayout.headerSides(JSpaceMetrics(cpu: true, gpu: true, power: true))
        // Two tabs (≈ 20 pt icon + padding) and 2 + 2 pt around the pill on the left.
        let tabs = 2 * (20 + 2 * JSpaceIndicatorLayout.headerTabPadding)
        XCTAssertLessThanOrEqual(JSpaceIndicatorLayout.headerPillWidth(all.left) + tabs + 4, wing)
        // Camera, gear, battery (30 pt each, 4 pt gaps) on the right.
        XCTAssertLessThanOrEqual(JSpaceIndicatorLayout.headerPillWidth(all.right) + 4 + 3 * 30 + 3 * 4, wing)
    }

    func testNothingSelectedHidesSurfaces() {
        let none = JSpaceMetrics(network: false, ram: false, disk: false, cpu: false)
        XCTAssertFalse(JSpaceIndicatorLayout.isVisible(enabled: true, connected: true, hasState: true, metrics: none))
        XCTAssertFalse(JSpaceHeaderStatsRule.isVisible(
            integration: true, enabled: true, connected: true, hasState: true, onSystemPage: false, metrics: none))
    }

    func testCompactRowItemsFollowSelection() {
        XCTAssertEqual(JSpaceIndicatorLayout.compactItems(JSpaceMetrics()), [.up, .down, .ram, .disk])
        var m = JSpaceMetrics(); m.network = false; m.cpu = true
        XCTAssertEqual(JSpaceIndicatorLayout.compactItems(m), [.cpu, .ram, .disk])
        XCTAssertEqual(
            JSpaceIndicatorLayout.compactItems(JSpaceMetrics(network: false, ram: false, disk: false, cpu: false)), [])
    }

    func testWattsFormat() {
        XCTAssertEqual(JSpaceFormat.watts(8.13), "8.1W")
        XCTAssertEqual(JSpaceFormat.watts(64.6), "65W")
        XCTAssertEqual(JSpaceFormat.watts(12, signed: true), "+12W")
        XCTAssertEqual(JSpaceFormat.watts(-3.24, signed: true), "−3.2W")
        XCTAssertEqual(JSpaceFormat.watts(0.01, signed: true), "0W")
        XCTAssertEqual(JSpaceFormat.watts(nil), "—")
    }

    func testPowerDecodesAndExplains() throws {
        let json = #"{"v":1,"state":{"cpu":10,"power":{"external":true,"charging":true,"fullyCharged":false,"batteryPercent":55,"adapterRatedW":140,"inW":48,"loadW":15,"batteryW":30}}}"#
        let state = try XCTUnwrap(JSpaceStateMessage.parse(json)?.state)
        let p = try XCTUnwrap(state.power)
        XCTAssertEqual(p.lossW, 3)
        XCTAssertEqual(p.mainW, 48)
        XCTAssertEqual(JSpacePowerText.explanation(p),
                       "Charger gives 48W of its 140 W: Mac uses 15W, battery takes 30W, 3.0W lost in conversion.")
        let held = JSpacePower(external: true, inW: 8.1, loadW: 8.1, batteryW: 0)
        XCTAssertTrue(JSpacePowerText.explanation(held).contains("held"))
        let onBattery = JSpacePower(external: false, loadW: 12, batteryW: -12)
        XCTAssertEqual(onBattery.mainW, 12)
        XCTAssertNil(onBattery.lossW)
    }

    func testOldSavedMetricsKeepChoiceAndGainNewKeys() throws {
        let old = Data(#"{"cpu":true,"disk":true,"network":true,"ram":false}"#.utf8)
        let m = try JSONDecoder().decode(JSpaceMetrics.self, from: old)
        XCTAssertTrue(m.cpu)
        XCTAssertFalse(m.ram)
        XCTAssertFalse(m.gpu)
        XCTAssertFalse(m.power)
    }

    func testExtrasJoinLighterWing() {
        let m = JSpaceMetrics(cpu: true, gpu: true, power: true)
        let w = JSpaceIndicatorLayout.wings(m)
        XCTAssertEqual(w.left.count + w.right.count, 5)
        XCTAssertTrue(w.left.contains(.network))
        XCTAssertTrue(w.left.contains(.power) || w.right.contains(.power))
        // Balanced within one column.
        XCTAssertLessThanOrEqual(
            abs(JSpaceIndicatorLayout.width(of: w.left) - JSpaceIndicatorLayout.width(of: w.right)),
            JSpaceIndicatorLayout.stackWidth + JSpaceIndicatorLayout.columnGap)
    }

    func testCompactRowsSplitByWidth() {
        let width = CompactWidth.default - 24
        // Network + RAM + disk + power = six slots, still one line.
        let four = JSpaceIndicatorLayout.compactItems(JSpaceMetrics(power: true))
        XCTAssertEqual(four.count, 6)
        XCTAssertEqual(JSpaceIndicatorLayout.compactRows(four, width: width).count, 1)
        // Everything: two lines, balanced.
        let all = JSpaceIndicatorLayout.compactItems(JSpaceMetrics(cpu: true, gpu: true, power: true))
        let rows = JSpaceIndicatorLayout.compactRows(all, width: width)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.flatMap { $0 }, all)
        for row in rows { XCTAssertLessThanOrEqual(JSpaceIndicatorLayout.lineWidth(row), width) }
        // The narrowest panel still fits the default four.
        let narrow = CompactWidth.range.lowerBound - 24
        XCTAssertEqual(JSpaceIndicatorLayout.compactRows(
            JSpaceIndicatorLayout.compactItems(JSpaceMetrics()), width: narrow).count, 1)
        XCTAssertEqual(JSpaceIndicatorLayout.compactRows([], width: width).count, 0)
    }

    func testAlertKindFilter() {
        let kinds = JSpaceAlertKinds()
        XCTAssertTrue(kinds.allows("ramPressure"))
        XCTAssertTrue(kinds.allows("diskLow"))
        XCTAssertFalse(kinds.allows("devPortStarted"))
        XCTAssertFalse(kinds.allows("devPortStopped"))
        XCTAssertTrue(kinds.allows("speedtestDone"))
        XCTAssertTrue(kinds.allows("somethingNew"))
    }

    func testHeaderStatsVisibility() {
        XCTAssertTrue(JSpaceHeaderStatsRule.isVisible(
            integration: true, enabled: true, connected: true, hasState: true, onSystemPage: false))
        XCTAssertFalse(JSpaceHeaderStatsRule.isVisible(
            integration: true, enabled: false, connected: true, hasState: true, onSystemPage: false))
        XCTAssertFalse(JSpaceHeaderStatsRule.isVisible(
            integration: false, enabled: true, connected: true, hasState: true, onSystemPage: false))
        XCTAssertFalse(JSpaceHeaderStatsRule.isVisible(
            integration: true, enabled: true, connected: false, hasState: true, onSystemPage: false))
        XCTAssertFalse(JSpaceHeaderStatsRule.isVisible(
            integration: true, enabled: true, connected: true, hasState: true, onSystemPage: true))
    }

    func testIndicatorsNeedEnabledConnectedAndState() {
        XCTAssertTrue(JSpaceIndicatorLayout.isVisible(enabled: true, connected: true, hasState: true))
        XCTAssertFalse(JSpaceIndicatorLayout.isVisible(enabled: false, connected: true, hasState: true))
        XCTAssertFalse(JSpaceIndicatorLayout.isVisible(enabled: true, connected: false, hasState: true))
        XCTAssertFalse(JSpaceIndicatorLayout.isVisible(enabled: true, connected: true, hasState: false))
    }

    func testAlertSeverityRoundTripsThroughSneakValue() {
        for severity in [JSpaceSeverity.info, .warning, .critical] {
            XCTAssertEqual(JSpaceAlertHUD.severity(forValue: JSpaceAlertHUD.value(for: severity)), severity)
        }
        XCTAssertEqual(JSpaceAlertHUD.severity(forValue: 7), .info)
    }

    func testAlertSymbolsAndWingWidth() {
        let ram = JSpaceEventMessage(
            kind: "ramPressure", severity: "warning", title: "RAM pressure cao",
            detail: "86% · Swap 2.1 GB")
        XCTAssertEqual(JSpaceAlertHUD.symbol(for: ram), "memorychip")
        let unknown = JSpaceEventMessage(kind: "new", severity: "critical", title: "T", detail: nil)
        XCTAssertEqual(JSpaceAlertHUD.symbol(for: unknown), "exclamationmark.triangle")

        let width = JSpaceAlertHUD.inlineWingWidth(for: ram)
        XCTAssertGreaterThanOrEqual(width, 100)
        XCTAssertLessThanOrEqual(width, 190)
        XCTAssertEqual(JSpaceAlertHUD.inlineWingWidth(for: nil), 100)
        let long = JSpaceEventMessage(
            kind: "x", severity: nil, title: String(repeating: "W", count: 80), detail: nil)
        XCTAssertEqual(JSpaceAlertHUD.inlineWingWidth(for: long), 190)
    }

    func testSystemAlertPeekIgnoresOSDReplacement() {
        XCTAssertTrue(BoringViewCoordinator.sneakPeekAllowed(type: .systemAlert, osdReplacement: false))
        XCTAssertTrue(BoringViewCoordinator.sneakPeekAllowed(type: .systemAlert, osdReplacement: true))
        XCTAssertFalse(BoringViewCoordinator.sneakPeekAllowed(type: .volume, osdReplacement: false))
    }
}
