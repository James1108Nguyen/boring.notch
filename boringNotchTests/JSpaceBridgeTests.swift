//
//  JSpaceBridgeTests.swift
//  boringNotchTests
//

import XCTest

@testable import boringNotch

final class JSpaceBridgeTests: XCTestCase {
    /// The StateMessage example from JSpace's docs/notch-bridge.md.
    static let documentedState =
        #"{"v":1,"uuid":null,"error":null,"errorMessage":null,"state":{"cpu":23.5,"gpu":4.0,"ramUsedGB":11.2,"ramTotalGB":16.0,"ramPressure":38.0,"swapUsedGB":0.4,"cachedFilesGB":3.1,"diskFreeGB":120.4,"diskTotalGB":494.4,"netUpBps":10240,"netDownBps":524288,"cpuTempC":52.0,"thermal":"Nominal","refreshInterval":1,"topProcesses":[{"pid":812,"name":"Xcode","cpu":41.2,"ramMB":2140,"protected":false}],"devPorts":[{"port":3000,"pid":4242,"process":"node"}]}}"#

    func testDecodesDocumentedState() throws {
        let message = try XCTUnwrap(JSpaceStateMessage.parse(Self.documentedState))
        XCTAssertNil(message.uuid)
        XCTAssertNil(message.error)
        let state = try XCTUnwrap(message.state)
        XCTAssertEqual(state.cpu, 23.5)
        XCTAssertEqual(state.ramPressure, 38)
        XCTAssertEqual(state.netDownBps, 524288)
        XCTAssertEqual(state.thermal, "Nominal")
        XCTAssertEqual(state.refreshInterval, 1)
        XCTAssertEqual(
            state.topProcesses,
            [JSpaceProcess(pid: 812, name: "Xcode", cpu: 41.2, ramMB: 2140, isProtected: false)])
        XCTAssertEqual(state.devPorts, [JSpaceDevPort(port: 3000, pid: 4242, process: "node")])
        XCTAssertEqual(try XCTUnwrap(state.ramUsedFraction), 0.7, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(state.diskUsedFraction), (494.4 - 120.4) / 494.4, accuracy: 0.0001)
    }

    func testMissingFieldsDecodeAsNilAndEmpty() throws {
        let message = try XCTUnwrap(JSpaceStateMessage.parse(#"{"v":1,"state":{}}"#))
        let state = try XCTUnwrap(message.state)
        XCTAssertNil(state.cpu)
        XCTAssertNil(state.ramPressure)
        XCTAssertNil(state.ramUsedFraction)
        XCTAssertEqual(state.topProcesses, [])
        XCTAssertEqual(state.devPorts, [])
    }

    func testIgnoresUnknownKeysAndBadEntries() throws {
        let text =
            #"{"v":1,"future":true,"state":{"cpu":"high","ramPressure":12,"newGauge":3,"topProcesses":[{"pid":1,"name":"launchd","protected":true},{"name":"no pid"}],"devPorts":[{"port":"x"},{"port":5173,"pid":9}]}}"#
        let state = try XCTUnwrap(JSpaceStateMessage.parse(text)?.state)
        XCTAssertNil(state.cpu, "a wrong type reads as missing")
        XCTAssertEqual(state.ramPressure, 12)
        XCTAssertEqual(state.topProcesses.map(\.pid), [1])
        XCTAssertEqual(state.devPorts.map(\.port), [5173])
        XCTAssertNil(state.devPorts[0].process)
    }

    func testErrorReplyWithoutState() throws {
        let text = #"{"v":1,"uuid":"U","error":"protected","errorMessage":"Không thể dừng tiến trình hệ thống"}"#
        let message = try XCTUnwrap(JSpaceStateMessage.parse(text))
        XCTAssertEqual(message.uuid, "U")
        XCTAssertEqual(message.error, "protected")
        XCTAssertNil(message.state)
    }

    func testRejectsOtherVersionsAndGarbage() {
        let v2 = Self.documentedState.replacingOccurrences(of: #""v":1"#, with: #""v":2"#)
        XCTAssertNil(JSpaceStateMessage.parse(v2))
        XCTAssertNil(JSpaceStateMessage.parse("hello"))
        XCTAssertNil(JSpaceStateMessage.parse("{}"))
        XCTAssertNil(JSpaceEventMessage.parse(#"{"v":2,"kind":"diskLow","title":"x"}"#))
        XCTAssertNil(JSpaceEventMessage.parse(#"{"v":1,"kind":"diskLow"}"#), "title is required")
    }

    func testProtectedProcessesCannotBeKilled() {
        XCTAssertFalse(JSpaceProcess(pid: 400, name: "WindowServer", isProtected: true).canKill)
        XCTAssertFalse(JSpaceProcess(pid: 1, name: "launchd").canKill)
        XCTAssertFalse(JSpaceProcess(pid: 0).canKill)
        XCTAssertTrue(JSpaceProcess(pid: 812, name: "Xcode", isProtected: false).canKill)
        XCTAssertTrue(JSpaceProcess(pid: 812).canKill, "missing `protected` is not protected")
        XCTAssertFalse(JSpaceDevPort(port: 80, pid: 1).canKill)
        XCTAssertTrue(JSpaceDevPort(port: 3000, pid: 4242).canKill)
    }

    // MARK: Events

    func testDecodesDocumentedEvent() throws {
        let event = try XCTUnwrap(
            JSpaceEventMessage.parse(
                #"{"v":1,"kind":"ramPressure","severity":"warning","title":"RAM pressure cao","detail":"86% · Swap 2.1 GB"}"#
            ))
        XCTAssertEqual(event.kind, "ramPressure")
        XCTAssertEqual(event.severity, .warning)
        XCTAssertEqual(event.title, "RAM pressure cao")
        XCTAssertEqual(event.detail, "86% · Swap 2.1 GB")
        XCTAssertFalse(event.isActionDone)
    }

    func testEventSeverityFallbacks() throws {
        let unknown = try XCTUnwrap(
            JSpaceEventMessage.parse(#"{"v":1,"kind":"x","severity":"apocalyptic","title":"T"}"#))
        XCTAssertEqual(unknown.severity, .info)
        XCTAssertNil(unknown.detail)
        let missing = try XCTUnwrap(
            JSpaceEventMessage.parse(#"{"v":1,"kind":"actionDone","title":"Đã xoá cache DNS"}"#))
        XCTAssertEqual(missing.severity, .info)
        XCTAssertTrue(missing.isActionDone)
        let critical = try XCTUnwrap(
            JSpaceEventMessage.parse(#"{"v":1,"kind":"diskLow","severity":"critical","title":"T","extra":1}"#))
        XCTAssertEqual(critical.severity, .critical)
    }

    // MARK: Requests

    func testRequestJSONShape() {
        XCTAssertEqual(
            JSpaceRequest.subscribe(uuid: "U").json(),
            #"{"command":"subscribe","parameters":{"client":"boring.notch"},"uuid":"U","v":1}"#)
        XCTAssertEqual(
            JSpaceRequest.unsubscribe(uuid: "U").json(),
            #"{"command":"unsubscribe","parameters":{"client":"boring.notch"},"uuid":"U","v":1}"#)
        XCTAssertEqual(
            JSpaceRequest.getState(uuid: "U").json(),
            #"{"command":"getState","parameters":{},"uuid":"U","v":1}"#)
        XCTAssertEqual(
            JSpaceRequest.killProcess(pid: 812, uuid: "U").json(),
            #"{"command":"killProcess","parameters":{"pid":"812"},"uuid":"U","v":1}"#)
        XCTAssertEqual(
            JSpaceRequest.killPort(pid: 4242, port: 3000, uuid: "U").json(),
            #"{"command":"killPort","parameters":{"pid":"4242","port":"3000"},"uuid":"U","v":1}"#)
        XCTAssertEqual(
            JSpaceRequest.flushDNS(uuid: "U").json(),
            #"{"command":"flushDNS","parameters":{},"uuid":"U","v":1}"#)
        XCTAssertEqual(
            JSpaceRequest.purgeRAM(uuid: "U").json(),
            #"{"command":"purgeRAM","parameters":{},"uuid":"U","v":1}"#)
        XCTAssertEqual(
            JSpaceRequest.openPopover(.system, uuid: "U").json(),
            #"{"command":"openPopover","parameters":{"tab":"system"},"uuid":"U","v":1}"#)
        XCTAssertEqual(
            JSpaceRequest.openDashboard(uuid: "U").json(),
            #"{"command":"openDashboard","parameters":{},"uuid":"U","v":1}"#)
    }

    func testActionsMapToRequests() {
        XCTAssertEqual(
            JSpaceAction.killProcess(pid: 9, name: "node").request(uuid: "U"),
            .killProcess(pid: 9, uuid: "U"))
        XCTAssertEqual(
            JSpaceAction.killPort(pid: 9, port: 5173).request(uuid: "U"),
            .killPort(pid: 9, port: 5173, uuid: "U"))
        XCTAssertEqual(JSpaceAction.flushDNS.request(uuid: "U"), .flushDNS(uuid: "U"))
        XCTAssertEqual(JSpaceAction.purgeRAM.request(uuid: "U"), .purgeRAM(uuid: "U"))
        XCTAssertEqual(JSpaceAction.openPopover.request(uuid: "U"), .openPopover(.system, uuid: "U"))
        XCTAssertEqual(JSpaceAction.openDashboard.request(uuid: "U"), .openDashboard(uuid: "U"))
        XCTAssertTrue(JSpaceAction.purgeRAM.expectsActionDone)
        XCTAssertFalse(JSpaceAction.openDashboard.expectsActionDone)
    }

    func testErrorText() {
        XCTAssertEqual(JSpaceErrorText.text(error: "protected", errorMessage: "Bảo vệ"), "Bảo vệ")
        XCTAssertEqual(
            JSpaceErrorText.text(error: "protected", errorMessage: nil),
            "Tiến trình hệ thống được bảo vệ")
        XCTAssertEqual(JSpaceErrorText.text(error: "failed", errorMessage: ""), "Thao tác thất bại")
        XCTAssertEqual(JSpaceErrorText.text(error: "weird", errorMessage: nil), "Lỗi: weird")
        XCTAssertNil(JSpaceErrorText.text(error: nil, errorMessage: nil))
    }
}
