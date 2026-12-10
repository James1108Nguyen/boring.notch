//
//  JSpaceDisplaySettingsTests.swift
//  boringNotchTests
//
//  Warning-colour rules and the closed-notch arrangement.
//

import SwiftUI
import XCTest
@testable import boringNotch

final class JSpaceDisplaySettingsTests: XCTestCase {

    // MARK: Colours

    func testDefaultsMatchTodaysThresholds() {
        let c = JSpaceColorSettings()
        XCTAssertEqual(c.level(.cpu, 49), .normal)
        XCTAssertEqual(c.level(.cpu, 50), .elevated)
        XCTAssertEqual(c.level(.cpu, 80), .high)
        XCTAssertEqual(c.level(.gpu, 50), .elevated)
        XCTAssertEqual(c.level(.ram, 59), .normal)
        XCTAssertEqual(c.level(.ram, 60), .elevated)
        XCTAssertEqual(c.level(.ram, 80), .high)
        XCTAssertEqual(c.level(.disk, 0.84), .normal)
        XCTAssertEqual(c.level(.disk, 0.85), .elevated)
        XCTAssertEqual(c.level(.disk, 0.92), .high)
        XCTAssertEqual(c.level(.cpu, nil), .normal)
        XCTAssertTrue(c.enabled)
        XCTAssertTrue(c.powerColors)
    }

    func testRuleOffOrMasterOffIsNormal() {
        var c = JSpaceColorSettings()
        c.cpu.on = false
        XCTAssertEqual(c.level(.cpu, 95), .normal)
        XCTAssertEqual(c.level(.gpu, 95), .high)
        c.enabled = false
        XCTAssertEqual(c.level(.ram, 99), .normal)
        XCTAssertEqual(c.level(.gpu, 95), .normal)
    }

    func testHighClampsToElevated() {
        var c = JSpaceColorSettings()
        c[.cpu] = JSpaceThresholdRule(on: true, elevated: 70, high: 40)
        XCTAssertEqual(c.level(.cpu, 69), .normal)
        XCTAssertEqual(c.level(.cpu, 70), .high)
    }

    func testColorsDecodeWithMissingKeys() throws {
        let c = try JSONDecoder().decode(JSpaceColorSettings.self, from: Data(#"{"enabled":false}"#.utf8))
        XCTAssertFalse(c.enabled)
        XCTAssertEqual(c.cpu.elevated, 50)
        XCTAssertEqual(c.disk.high, 92)
        XCTAssertTrue(c.powerColors)
    }

    func testRGBARoundTrip() throws {
        let rgba = JSpaceRGBA(r: 1, g: 0.5, b: 0, a: 1)
        let back = try JSONDecoder().decode(JSpaceRGBA.self, from: JSONEncoder().encode(rgba))
        XCTAssertEqual(back, rgba)
    }

    func testDefaultColorsAreTheSystemOnes() {
        // nil = SwiftUI's own .orange / .red, exactly what the notch drew before.
        let c = JSpaceColorSettings()
        XCTAssertNil(c.elevatedColor)
        XCTAssertNil(c.highColor)
        XCTAssertEqual(c.color(for: .elevated), .orange)
        XCTAssertEqual(c.color(for: .high), .red)
    }

    func testRGBAFromUnconvertibleColorDoesNotCrash() {
        let pattern = NSColor(patternImage: NSImage(size: NSSize(width: 2, height: 2)))
        let rgba = JSpaceRGBA(Color(nsColor: pattern))
        XCTAssertEqual(rgba, JSpaceRGBA(r: 1, g: 1, b: 1))
    }

    // MARK: Arrangement

    func testOverwideArrangementFallsBackToAutomatic() {
        let all = JSpaceMetrics(cpu: true, gpu: true, power: true)
        // Everything on the left, RAM and SSD apart: 226 pt — too wide for a 640 pt window.
        let lopsided = JSpaceArrangement(left: [.network, .ram, .cpu, .disk, .gpu, .power], right: [])
        let centre: CGFloat = 200
        let maxWing = JSpaceIndicatorLayout.maxClosedWingWidth(centerWidth: centre)
        XCTAssertLessThan(maxWing, 226)
        let w = JSpaceIndicatorLayout.closedWings(all, lopsided, maxWingWidth: maxWing)
        let auto = JSpaceIndicatorLayout.wings(all)
        XCTAssertEqual(w.left, auto.left)
        XCTAssertEqual(w.right, auto.right)
        XCTAssertFalse(JSpaceIndicatorLayout.fits(all, lopsided, maxWingWidth: maxWing))
        // A balanced arrangement is kept.
        let balanced = JSpaceArrangement(left: [.cpu, .gpu, .network], right: [.ram, .disk, .power])
        XCTAssertTrue(JSpaceIndicatorLayout.fits(all, balanced, maxWingWidth: maxWing))
        XCTAssertEqual(JSpaceIndicatorLayout.closedWings(all, balanced, maxWingWidth: maxWing).left, [.cpu, .gpu, .network])
    }

    func testArrangementRepairs() throws {
        let a = try JSONDecoder().decode(
            JSpaceArrangement.self, from: Data(#"{"left":["cpu","cpu","bogus"],"right":["ram"]}"#.utf8))
        XCTAssertEqual(a.left, [.cpu])
        XCTAssertEqual(a.right, [.ram, .network, .disk, .gpu, .power])
        let b = JSpaceArrangement(left: [.gpu, .gpu], right: [.gpu])
        XCTAssertEqual(b.left, [.gpu])
        XCTAssertEqual(b.right, [.network, .ram, .disk, .cpu, .power])
    }

    func testMovingAcrossCamera() {
        let a = JSpaceArrangement(left: [.cpu, .network], right: [.ram, .disk, .gpu, .power])
        let moved = a.moving(.network, to: .right, before: .ram)
        XCTAssertEqual(moved.left, [.cpu])
        XCTAssertEqual(moved.right, [.network, .ram, .disk, .gpu, .power])
        let appended = a.moving(.power, to: .left, before: nil)
        XCTAssertEqual(appended.left, [.cpu, .network, .power])
        XCTAssertEqual(appended.right, [.ram, .disk, .gpu])
        // Dropping on itself changes nothing.
        XCTAssertEqual(a.moving(.cpu, to: .left, before: .cpu), a)
    }

    func testClosedWingsMergeOnlyAdjacentRamDisk() {
        let all = JSpaceMetrics(cpu: true, gpu: true, power: true)
        let together = JSpaceArrangement(left: [.cpu, .network, .gpu, .power], right: [.ram, .disk])
        XCTAssertEqual(JSpaceIndicatorLayout.closedWings(all, together).right, [.memoryAndDisk])
        let apart = JSpaceArrangement(left: [.network, .gpu, .power], right: [.ram, .cpu, .disk])
        XCTAssertEqual(JSpaceIndicatorLayout.closedWings(all, apart).right, [.ram, .cpu, .disk])
    }

    func testClosedWingsSkipUnticked() {
        let m = JSpaceMetrics(network: true, ram: true, disk: false, cpu: true)
        let a = JSpaceArrangement(left: [.cpu, .gpu, .network], right: [.ram, .disk, .power])
        let w = JSpaceIndicatorLayout.closedWings(m, a)
        XCTAssertEqual(w.left, [.cpu, .network])
        XCTAssertEqual(w.right, [.ram])
    }

    func testNilArrangementIsAutomatic() {
        let m = JSpaceMetrics(cpu: true, gpu: true, power: true)
        let auto = JSpaceIndicatorLayout.wings(m)
        let w = JSpaceIndicatorLayout.closedWings(m, nil)
        XCTAssertEqual(w.left, auto.left)
        XCTAssertEqual(w.right, auto.right)
        XCTAssertEqual(JSpaceIndicatorLayout.closedWingWidth(m, nil), JSpaceIndicatorLayout.wingWidth(m))
    }

    func testLopsidedWingWidth() {
        let m = JSpaceMetrics()
        let a = JSpaceArrangement(left: JSpaceItem.allCases, right: [])
        let w = JSpaceIndicatorLayout.closedWings(m, a)
        XCTAssertEqual(w.right, [])
        XCTAssertEqual(JSpaceIndicatorLayout.closedWingWidth(m, a), JSpaceIndicatorLayout.width(of: w.left))
    }

    func testFreezeAutoLayout() {
        for m in [JSpaceMetrics(), JSpaceMetrics(cpu: true), JSpaceMetrics(cpu: true, gpu: true, power: true)] {
            let auto = JSpaceIndicatorLayout.wings(m)
            let frozen = JSpaceIndicatorLayout.arrangement(from: auto)
            let w = JSpaceIndicatorLayout.closedWings(m, frozen)
            XCTAssertEqual(w.left, auto.left)
            // Automatic layout may split RAM / SSD into two columns to balance;
            // frozen, adjacent RAM + SSD merge again — the same items either way.
            XCTAssertEqual(
                w.right.flatMap(JSpaceIndicatorLayout.items(in:)),
                auto.right.flatMap(JSpaceIndicatorLayout.items(in:)))
        }
    }
}
