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
        // SneakContentType is not CaseIterable, so every case is listed.
        let all: [SneakContentType] = [
            .brightness, .volume, .backlight, .music, .mic, .battery, .download, .earbuds,
        ]
        let bypass: Set<SneakContentType> = [.music, .earbuds]
        for type in all {
            XCTAssertEqual(
                BoringViewCoordinator.sneakPeekAllowed(type: type, osdReplacement: false),
                bypass.contains(type), "\(type) with osdReplacement off")
            XCTAssertTrue(
                BoringViewCoordinator.sneakPeekAllowed(type: type, osdReplacement: true),
                "\(type) with osdReplacement on")
        }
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
        let titles = [0, 1, 2, 10, 11].map { JBudsHUD.title(forValue: CGFloat($0)) }
        for title in titles {
            let measured = (title as NSString).size(withAttributes: [.font: font]).width
            XCTAssertGreaterThanOrEqual(unhovered, 25 + measured, "\(title) is clipped")
        }
    }

    func testTitleForValue() {
        XCTAssertEqual(JBudsHUD.title(forValue: 0), "Off")
        XCTAssertEqual(JBudsHUD.title(forValue: 1), "Noise Cancellation")
        XCTAssertEqual(JBudsHUD.title(forValue: 2), "Transparency")
        XCTAssertEqual(JBudsHUD.title(forValue: 10), "Connected")
        XCTAssertEqual(JBudsHUD.title(forValue: 11), "Disconnected")
        XCTAssertEqual(JBudsHUD.title(forValue: 7), "Earbuds")
        XCTAssertEqual(JBudsHUD.title(forValue: 12), "Earbuds")
        XCTAssertEqual(JBudsHUD.title(forValue: .nan), "Earbuds")
        XCTAssertEqual(JBudsHUD.title(forValue: .infinity), "Earbuds")
        XCTAssertEqual(JBudsHUD.title(forValue: -.infinity), "Earbuds")
    }

    func testBatteryText() {
        XCTAssertEqual(
            JBudsHUD.batteryText(JBudsState(connected: true, batteryLeft: 100, batteryRight: 100)),
            "L 100 · R 100")
        XCTAssertEqual(
            JBudsHUD.batteryText(JBudsState(connected: true, batteryLeft: nil, batteryRight: 96)),
            "R 96")
        XCTAssertEqual(
            JBudsHUD.batteryText(JBudsState(connected: true, batteryLeft: 100, batteryRight: nil)),
            "L 100")
        XCTAssertEqual(JBudsHUD.batteryText(JBudsState(connected: true)), "")
        XCTAssertEqual(JBudsHUD.batteryText(nil), "")
    }

    func testConnectionValuesDoNotCollideWithModes() {
        let modeValues = JBudsNoiseMode.allCases.map { CGFloat($0.rawValue) }
        XCTAssertFalse(modeValues.contains(JBudsHUD.connectedValue))
        XCTAssertFalse(modeValues.contains(JBudsHUD.disconnectedValue))
        XCTAssertEqual(JBudsHUD.connectedValue, 10)
        XCTAssertEqual(JBudsHUD.disconnectedValue, 11)
    }

    func testHUDEventSneakPeekValueAndIcon() {
        XCTAssertEqual(JBudsHUDEvent.mode(.ambient).sneakValue, 2)
        XCTAssertEqual(JBudsHUDEvent.mode(.ambient).icon, JBudsNoiseMode.ambient.symbolName)
        XCTAssertEqual(JBudsHUDEvent.connection(.connected).sneakValue, 10)
        XCTAssertEqual(JBudsHUDEvent.connection(.connected).icon, "airpods.pro")
        XCTAssertEqual(JBudsHUDEvent.connection(.disconnected).sneakValue, 11)
        XCTAssertEqual(JBudsHUDEvent.connection(.disconnected).icon, "airpods.pro")
    }

    func testGlyphOpacityDimsOnlyDisconnected() {
        for value: CGFloat in [0, 1, 2, 10, 7] {
            XCTAssertEqual(JBudsHUD.glyphOpacity(forValue: value), 1, "value \(value)")
        }
        XCTAssertEqual(JBudsHUD.glyphOpacity(forValue: 11), JBudsSlotPresentation.dimmedOpacity)
    }

    func testDetailTextRightWing() {
        let state = JBudsState(connected: true, batteryLeft: 90, batteryRight: 88)
        // Modes and "connected" show the battery; "disconnected" shows nothing,
        // even if a stale state still carries levels.
        for value: CGFloat in [0, 1, 2, 10] {
            XCTAssertEqual(
                JBudsHUD.detailText(forValue: value, state: state), "L 90 · R 88", "value \(value)")
        }
        XCTAssertEqual(JBudsHUD.detailText(forValue: 11, state: state), "")
        XCTAssertEqual(JBudsHUD.detailText(forValue: 10, state: nil), "")
    }
}
