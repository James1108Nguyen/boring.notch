//
//  JBudsBridgeTests.swift
//  boringNotchTests
//

import AppKit
import XCTest

@testable import boringNotch

final class JBudsBridgeTests: XCTestCase {
    private let documentedReply =
        #"{"pending":false,"state":{"ancType":4,"batteryCase":80,"batteryLeft":95,"batteryRight":95,"connected":true,"deviceName":"EarFun Air Pro 4","firmware":"1.2.3","noiseMode":1},"uuid":"6F1C2B7E","v":1}"#

    func testDecodesDocumentedReply() throws {
        let message = try XCTUnwrap(JBudsStateMessage.parse(documentedReply))
        XCTAssertEqual(message.uuid, "6F1C2B7E")
        XCTAssertEqual(message.state.mode, .anc)
        XCTAssertEqual(message.state.anc, .adaptive)
        XCTAssertEqual(message.state.batteryLeft, 95)
        XCTAssertEqual(message.state.batteryRight, 95)
        XCTAssertEqual(message.state.batteryCase, 80)
        XCTAssertFalse(message.pending)
        XCTAssertNil(message.error)
    }

    func testDecodesNotConnectedError() throws {
        let text =
            #"{"error":"notConnected","errorMessage":"not connected","pending":false,"state":{"connected":false},"uuid":"0C6B","v":1}"#
        let message = try XCTUnwrap(JBudsStateMessage.parse(text))
        XCTAssertEqual(message.error, "notConnected")
        XCTAssertEqual(message.errorMessage, "not connected")
        XCTAssertFalse(message.state.connected)
        XCTAssertNil(message.state.mode)
        XCTAssertNil(message.state.batteryLeft)
    }

    func testRejectsOtherVersionsAndGarbage() {
        let v2 = documentedReply.replacingOccurrences(of: #""v":1"#, with: #""v":2"#)
        XCTAssertNotEqual(v2, documentedReply)
        XCTAssertNil(JBudsStateMessage.parse(v2))
        XCTAssertNil(JBudsStateMessage.parse("hello"))
        XCTAssertNil(JBudsStateMessage.parse("{}"))
    }

    func testIgnoresUnknownKeysAndValues() throws {
        let text =
            #"{"pending":false,"pendingMode":2,"state":{"connected":true,"noiseMode":9},"v":1}"#
        let message = try XCTUnwrap(JBudsStateMessage.parse(text))
        XCTAssertEqual(message.state.noiseMode, 9)
        XCTAssertNil(message.state.mode)
        XCTAssertNil(message.uuid)
    }

    func testRequestJSONShape() {
        XCTAssertEqual(
            JBudsRequest.getState(uuid: "U").json(),
            #"{"command":"getState","parameters":{},"uuid":"U","v":1}"#)
        XCTAssertEqual(
            JBudsRequest.setNoiseMode(.ambient, uuid: "U").json(),
            #"{"command":"setNoiseMode","parameters":{"mode":"ambient"},"uuid":"U","v":1}"#)
        XCTAssertEqual(
            JBudsRequest.setAncType(.earAdaptive, uuid: "U").json(),
            #"{"command":"setAncType","parameters":{"ancType":"ear"},"uuid":"U","v":1}"#)
        XCTAssertEqual(
            JBudsRequest.setTransparencyType(.standard, uuid: "U").json(),
            #"{"command":"setTransparencyType","parameters":{"transparencyType":"default"},"uuid":"U","v":1}"#)
        XCTAssertEqual(
            JBudsRequest.showPanel(uuid: "U").json(),
            #"{"command":"showPanel","parameters":{},"uuid":"U","v":1}"#)
        XCTAssertEqual(
            JBudsRequest.cycle(uuid: "U").json(),
            #"{"command":"cycle","parameters":{},"uuid":"U","v":1}"#)
    }

    func testNamesLabelsSymbols() {
        XCTAssertEqual(JBudsNoiseMode.off.label, "Off")
        XCTAssertEqual(JBudsNoiseMode.anc.label, "Noise Cancellation")
        XCTAssertEqual(JBudsNoiseMode.ambient.label, "Transparency")

        XCTAssertEqual(JBudsNoiseMode.off.symbolName, "person.fill")
        XCTAssertEqual(JBudsNoiseMode.anc.symbolName, "person.and.background.striped.horizontal")
        XCTAssertEqual(JBudsNoiseMode.ambient.symbolName, "person.and.background.dotted")

        for name in JBudsNoiseMode.allCases.map(\.symbolName) + ["airpods.pro"] {
            XCTAssertNotNil(
                NSImage(systemSymbolName: name, accessibilityDescription: nil), "missing symbol \(name)")
        }

        XCTAssertEqual(JBudsNoiseMode.off.next, .anc)
        XCTAssertEqual(JBudsNoiseMode.anc.next, .ambient)
        XCTAssertEqual(JBudsNoiseMode.ambient.next, .off)

        XCTAssertEqual(JBudsNoiseMode.off.wireName, "off")
        XCTAssertEqual(JBudsNoiseMode.anc.wireName, "anc")
        XCTAssertEqual(JBudsNoiseMode.ambient.wireName, "ambient")

        XCTAssertEqual(
            JBudsAncType.allCases.map(\.label),
            ["Strong", "Balanced", "Adaptive (environment)", "Adaptive (ear)", "Wind"])
        XCTAssertEqual(
            JBudsAncType.allCases.map(\.cliName), ["strong", "balanced", "adaptive", "ear", "wind"])
        XCTAssertEqual(JBudsTransparencyType.allCases.map(\.label), ["Default", "Natural"])
        XCTAssertEqual(JBudsTransparencyType.allCases.map(\.cliName), ["default", "natural"])
    }
}
