//
//  JBudsHUDTests.swift
//  boringNotchTests
//
//  The closed-notch HUD for the earbuds' noise mode. These tests are pure: none
//  of them touches the user's real `osdReplacement` (it has live subscribers in
//  the app host), so the gate is covered through `sneakPeekAllowed`.
//

import AppKit
import XCTest

@testable import boringNotch

final class JBudsHUDTests: XCTestCase {
    func testSneakPeekAllowedBypassesOSDReplacementForEarbudsOnly() {
        XCTAssertTrue(BoringViewCoordinator.sneakPeekAllowed(type: .earbuds, osdReplacement: false))
        XCTAssertFalse(BoringViewCoordinator.sneakPeekAllowed(type: .volume, osdReplacement: false))
        XCTAssertTrue(BoringViewCoordinator.sneakPeekAllowed(type: .music, osdReplacement: false))
        XCTAssertTrue(BoringViewCoordinator.sneakPeekAllowed(type: .volume, osdReplacement: true))
    }

    func testInlineWingWidthOnlyWidensEarbuds() {
        XCTAssertEqual(JBudsHUD.inlineWingWidth(for: .volume), 100)
        XCTAssertEqual(JBudsHUD.inlineWingWidth(for: .mic), 100)
        XCTAssertGreaterThan(JBudsHUD.inlineWingWidth(for: .earbuds), 100)
    }

    func testEarbudsWingFitsLongestTitleUnhovered() {
        // InlineOSD subtracts 12 when the notch is not hovered; the icon (20),
        // the HStack spacing (5) and the text must still fit in what remains.
        let font = NSFont.systemFont(
            ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .medium)
        let unhovered = JBudsHUD.inlineWingWidth(for: .earbuds) - 12
        for mode in JBudsNoiseMode.allCases {
            let measured = (mode.label as NSString).size(withAttributes: [.font: font]).width
            XCTAssertGreaterThanOrEqual(unhovered, 25 + measured, "\(mode.label) is clipped")
        }
    }

    func testTitleForValue() {
        XCTAssertEqual(JBudsHUD.title(forValue: 0), "Off")
        XCTAssertEqual(JBudsHUD.title(forValue: 1), "Noise Cancellation")
        XCTAssertEqual(JBudsHUD.title(forValue: 2), "Transparency")
        XCTAssertEqual(JBudsHUD.title(forValue: 7), "Earbuds")
    }

    func testBatteryText() {
        XCTAssertEqual(
            JBudsHUD.batteryText(JBudsState(connected: true, batteryLeft: 100, batteryRight: 100)),
            "L 100 · R 100")
        XCTAssertEqual(
            JBudsHUD.batteryText(JBudsState(connected: true, batteryLeft: nil, batteryRight: 96)),
            "R 96")
        XCTAssertEqual(JBudsHUD.batteryText(JBudsState(connected: true)), "")
        XCTAssertEqual(JBudsHUD.batteryText(nil), "")
    }
}
