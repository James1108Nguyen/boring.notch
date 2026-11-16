//
//  JBudsSlotTests.swift
//  boringNotchTests
//
//  The Noise control slot: its place in the slot picker, and the presentation
//  table that decides what the slot shows and what a click does. Both are pure,
//  so nothing here touches the user's `musicControlSlots` or `jbudsIntegration`.
//

import AppKit
import XCTest

@testable import boringNotch

final class JBudsSlotTests: XCTestCase {
    func testNoiseControlIsPickableButNotDefault() {
        XCTAssertEqual(MusicControlButton.noiseControl.rawValue, "noiseControl")
        XCTAssertEqual(MusicControlButton.noiseControl.label, "Noise control")
        XCTAssertEqual(MusicControlButton.noiseControl.iconName, "airpods.pro")
        XCTAssertTrue(MusicControlButton.pickerOptions.contains(.noiseControl))
        XCTAssertEqual(
            MusicControlButton.pickerOptions.firstIndex(of: .noiseControl),
            MusicControlButton.pickerOptions.firstIndex(of: .mediaOutput).map { $0 + 1 })
        XCTAssertFalse(MusicControlButton.defaultLayout.contains(.noiseControl))
        XCTAssertEqual(
            MusicControlButton.defaultLayout,
            [.shuffle, .previous, .playPause, .next, .mediaOutput])
    }

    func testDimmedStatesAreClearlyUnavailable() {
        // Dimmed means a clearly lower opacity and an "unavailable" badge, in every
        // state; neither alone is enough at a glance in the dark notch.
        XCTAssertEqual(JBudsSlotPresentation.dimmedOpacity, 0.35)
        XCTAssertEqual(JBudsSlotPresentation.unavailableBadge, "xmark.circle.fill")
        XCTAssertNotNil(
            NSImage(
                systemSymbolName: JBudsSlotPresentation.unavailableBadge,
                accessibilityDescription: nil))
        // SF Symbols has no slashed airpods.pro, which is why the badge is composited.
        XCTAssertNil(NSImage(systemSymbolName: "airpods.pro.slash", accessibilityDescription: nil))

        let disconnected = JBudsState(connected: false)
        let connected = JBudsState(connected: true, noiseMode: 1)
        let cases: [JBudsSlotPresentation] = [
            .make(availability: .disabled, state: nil, pendingTarget: nil),
            .make(availability: .notRunning, state: nil, pendingTarget: nil),
            .make(availability: .running, state: nil, pendingTarget: nil),
            .make(availability: .running, state: disconnected, pendingTarget: .anc),
            .make(availability: .running, state: connected, pendingTarget: nil),
            .make(availability: .running, state: connected, pendingTarget: .off),
            .make(availability: .notInstalled, state: nil, pendingTarget: nil),
        ]
        for slot in cases where !slot.hidden {
            XCTAssertEqual(
                slot.badge != nil, slot.dimmed, "badge and dimming go together: \(slot.help)")
        }
    }

    func testPresentationTable() {
        let connected = JBudsState(
            connected: true, deviceName: "James's Earbuds", noiseMode: 1, batteryLeft: 100,
            batteryRight: 100)
        let disconnected = JBudsState(connected: false)

        func make(
            _ availability: JBudsManager.Availability, _ state: JBudsState? = nil,
            pending: JBudsNoiseMode? = nil, externalPending: Bool = false
        ) -> JBudsSlotPresentation {
            JBudsSlotPresentation.make(
                availability: availability, state: state, pendingTarget: pending,
                externalPending: externalPending)
        }

        // Turned off in Settings.
        XCTAssertEqual(
            make(.disabled),
            JBudsSlotPresentation(
                hidden: false, symbol: "airpods.pro", dimmed: true, badge: "xmark.circle.fill", pulsing: false,
                help: "Turn on J-Buds in Settings › Earbuds", action: .openSettings))

        // Not installed: nothing to show.
        let missing = make(.notInstalled)
        XCTAssertTrue(missing.hidden)
        XCTAssertEqual(missing.action, .none)
        XCTAssertNil(missing.badge)

        // Installed, not running.
        XCTAssertEqual(
            make(.notRunning),
            JBudsSlotPresentation(
                hidden: false, symbol: "airpods.pro", dimmed: true, badge: "xmark.circle.fill", pulsing: false,
                help: "Open J-Buds", action: .openJBuds))

        // Running, earbuds not connected (no state yet, or a disconnected one).
        for state in [nil, disconnected] {
            XCTAssertEqual(
                make(.running, state),
                JBudsSlotPresentation(
                    hidden: false, symbol: "airpods.pro", dimmed: true, badge: "xmark.circle.fill", pulsing: false,
                    help: "Earbuds not connected", action: .showPicker))
        }

        // A disconnected or unknown state beats a stale pending target.
        for pendingState in [nil, disconnected] {
            XCTAssertEqual(
                make(.running, pendingState, pending: .anc),
                JBudsSlotPresentation(
                    hidden: false, symbol: "airpods.pro", dimmed: true, badge: "xmark.circle.fill", pulsing: false,
                    help: "Earbuds not connected", action: .showPicker))
        }

        // Connected with a mode this app does not know: the earbuds glyph, "Earbuds".
        var unknownMode = connected
        unknownMode.noiseMode = 9
        XCTAssertEqual(
            make(.running, unknownMode),
            JBudsSlotPresentation(
                hidden: false, symbol: "airpods.pro", dimmed: false, badge: nil, pulsing: false,
                help: "Earbuds", action: .showPicker))

        // Pending: the target's glyph, pulsing, never the old mode as current.
        XCTAssertEqual(
            make(.running, connected, pending: .ambient),
            JBudsSlotPresentation(
                hidden: false, symbol: "person.and.background.dotted", dimmed: false, badge: nil,
                pulsing: true, help: "Switching to Transparency", action: .showPicker))

        // A change made outside the notch (hotkey, Control Center): the mode in the
        // state may be the earbuds' echo that J-Buds has not confirmed, so the slot
        // pulses and does not claim it, but a click still opens the picker.
        var echoed = connected
        echoed.noiseMode = 2
        XCTAssertEqual(
            make(.running, echoed, externalPending: true),
            JBudsSlotPresentation(
                hidden: false, symbol: "person.and.background.dotted", dimmed: false, badge: nil,
                pulsing: true, help: "Switching…", action: .showPicker))
        // The notch's own target wins over the external flag.
        XCTAssertEqual(
            make(.running, echoed, pending: .off, externalPending: true),
            JBudsSlotPresentation(
                hidden: false, symbol: "person.fill", dimmed: false, badge: nil, pulsing: true,
                help: "Switching to Off", action: .showPicker))
        // Not connected still wins over the flag.
        XCTAssertEqual(
            make(.running, disconnected, externalPending: true),
            JBudsSlotPresentation(
                hidden: false, symbol: "airpods.pro", dimmed: true, badge: "xmark.circle.fill", pulsing: false,
                help: "Earbuds not connected", action: .showPicker))

        // Connected: the confirmed mode's glyph, and its label as the help.
        for mode in JBudsNoiseMode.allCases {
            var state = connected
            state.noiseMode = mode.rawValue
            XCTAssertEqual(
                make(.running, state),
                JBudsSlotPresentation(
                    hidden: false, symbol: mode.symbolName, dimmed: false, badge: nil, pulsing: false,
                    help: mode.label, action: .showPicker))
        }
    }

    // MARK: Placing the slot from the Earbuds pane

    func testPlacingReplacesShuffle() {
        XCTAssertEqual(
            JBudsSlotPresentation.placingNoiseControl(
                in: MusicControlButton.defaultLayout, limit: 5),
            [.noiseControl, .previous, .playPause, .next, .mediaOutput])
    }

    func testPlacingIsIdempotent() {
        let once = JBudsSlotPresentation.placingNoiseControl(
            in: MusicControlButton.defaultLayout, limit: 5)
        XCTAssertEqual(JBudsSlotPresentation.placingNoiseControl(in: once, limit: 5), once)

        // Already present somewhere other than shuffle's place: untouched, even with a shuffle.
        let elsewhere: [MusicControlButton] = [.shuffle, .previous, .playPause, .next, .noiseControl]
        XCTAssertEqual(
            JBudsSlotPresentation.placingNoiseControl(in: elsewhere, limit: 5), elsewhere)
    }

    func testPlacingPrefersShuffleOverAnEarlierEmptySlot() {
        XCTAssertEqual(
            JBudsSlotPresentation.placingNoiseControl(in: [.none, .previous, .shuffle], limit: 5),
            [.none, .previous, .noiseControl])
    }

    func testPlacingWithoutShuffleUsesEmptySlotThenAppends() {
        XCTAssertEqual(
            JBudsSlotPresentation.placingNoiseControl(in: [.previous, .none, .next], limit: 5),
            [.previous, .noiseControl, .next])
        XCTAssertEqual(
            JBudsSlotPresentation.placingNoiseControl(in: [.previous, .next], limit: 5),
            [.previous, .next, .noiseControl])
    }

    func testPlacingInAFullRowWithoutShuffleReplacesTheLastSlot() {
        XCTAssertEqual(
            JBudsSlotPresentation.placingNoiseControl(
                in: [.previous, .playPause, .next, .volume, .mediaOutput], limit: 5),
            [.previous, .playPause, .next, .volume, .noiseControl])
    }
}
