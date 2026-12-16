import IOKit
import XCTest
@testable import KeyOverlayCore

final class KeyboardMonitorDiagnosticsTests: XCTestCase {
    func testDescribeIOReturnCodes() {
        XCTAssertEqual(KeyboardMonitorDiagnostics.describe(kIOReturnSuccess), "成功")

        let exclusive = KeyboardMonitorDiagnostics.describe(kIOReturnExclusiveAccess)
        XCTAssertTrue(exclusive.contains("0xE00002C5"), exclusive)
        XCTAssertTrue(exclusive.contains("排他"), exclusive)

        let notPermitted = KeyboardMonitorDiagnostics.describe(kIOReturnNotPermitted)
        XCTAssertTrue(notPermitted.contains("0xE00002E2"), notPermitted)
        XCTAssertTrue(notPermitted.contains("権限"), notPermitted)

        let unknown = KeyboardMonitorDiagnostics.describe(IOReturn(bitPattern: 0x12345678))
        XCTAssertEqual(unknown, "0x12345678")
    }

    func testPerDeviceDiagnosticsSummaryIncludesOpenResultCountsAndRoute() {
        let summary = KeyboardMonitorDiagnostics(
            isRunning: true,
            managerOpenResult: kIOReturnExclusiveAccess,
            inputRoute: .perDevice,
            accessLabel: "許可済み",
            matchedDeviceCount: 3,
            accessibleDeviceCount: 1,
            exclusiveDeviceCount: 2,
            failedDeviceCount: 0,
            valueCallbackCount: 12,
            keyEventCount: 4,
            accessibleDeviceNames: ["Karabiner DriverKit VirtualHIDKeyboard 1.8.0"],
            unavailableDeviceNames: ["Apple Internal Keyboard / Trackpad", "Cornix"]
        ).summary

        XCTAssertTrue(summary.contains("入力監視中"), summary)
        XCTAssertTrue(summary.contains("デバイス 1/3 台"), summary)
        XCTAssertTrue(summary.contains("排他 2 台"), summary)
        XCTAssertTrue(summary.contains("open 0xE00002C5"), summary)
        XCTAssertTrue(summary.contains("経路 個別デバイス"), summary)
        XCTAssertTrue(summary.contains("値 12 / キー 4"), summary)
        XCTAssertTrue(summary.contains("入力監視 許可済み"), summary)
        XCTAssertTrue(summary.contains("監視: Karabiner DriverKit VirtualHIDKeyboard 1.8.0"), summary)
        XCTAssertTrue(summary.contains("除外:"), summary)
        XCTAssertTrue(summary.contains("Karabiner"), summary)
    }

    func testDiagnosticsSummaryGuidesWhenNoAccessibleDeviceOrNotRunning() {
        let none = KeyboardMonitorDiagnostics(
            isRunning: true,
            managerOpenResult: kIOReturnNotPermitted,
            inputRoute: .perDevice,
            accessLabel: "未許可（拒否）",
            matchedDeviceCount: 3,
            accessibleDeviceCount: 0,
            exclusiveDeviceCount: 0,
            failedDeviceCount: 3,
            valueCallbackCount: 0,
            keyEventCount: 0,
            accessibleDeviceNames: [],
            unavailableDeviceNames: ["Keyboard [0xE00002E2（権限なし）]"],
            lastFailure: "IOHIDManagerOpen 0xE00002E2（権限なし）"
        ).summary
        XCTAssertTrue(none.contains("デバイス 0/3 台"), none)
        XCTAssertTrue(none.contains("開始失敗 3 台"), none)
        XCTAssertTrue(none.contains("open 0xE00002E2"), none)
        XCTAssertTrue(none.contains("入力監視 未許可（拒否）"), none)
        XCTAssertTrue(none.contains("許可後に再起動が必要な場合があります"), none)
        XCTAssertTrue(none.contains("詳細: IOHIDManagerOpen"), none)

        let idle = KeyboardMonitorDiagnostics(isRunning: false, lastFailure: "something")
        XCTAssertTrue(idle.summary.contains("入力監視 開始失敗"))
        let stopped = KeyboardMonitorDiagnostics()
        XCTAssertEqual(stopped.summary, "入力監視 未開始")
    }

    @MainActor
    func testNoopMonitorDiagnostics() {
        let monitor = NoopKeyboardMonitor()
        XCTAssertEqual(monitor.diagnosticsText, "入力監視 未開始")
        monitor.start()
        XCTAssertTrue(monitor.diagnosticsText.contains("モック"))
        monitor.stop()
        XCTAssertEqual(monitor.diagnosticsText, "入力監視 未開始")
    }
}
