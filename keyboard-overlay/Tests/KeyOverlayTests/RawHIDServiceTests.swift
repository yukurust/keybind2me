import XCTest
@testable import KeyOverlayCore

@MainActor
final class RawHIDServiceTests: XCTestCase {
    private func makeKeymapBuffer() -> [UInt8] {
        let layers = 2
        let rows = 8
        let cols = 7
        var values = [UInt16](repeating: 0x0000, count: layers * rows * cols)
        func set(_ layer: Int, _ row: Int, _ col: Int, _ value: UInt16) {
            values[(layer * rows * cols) + (row * cols) + col] = value
        }
        set(0, 0, 0, 0x0004) // KC_A
        set(0, 3, 3, 0x5221) // MO(1)
        set(0, 7, 5, 0x5222) // MO(2)
        set(0, 0, 1, 0x001F) // KC_2
        set(1, 0, 0, 0x0001) // KC_TRNS
        set(1, 0, 1, 0x001E) // KC_1
        var bytes: [UInt8] = []
        bytes.reserveCapacity(values.count * 2)
        for value in values {
            bytes.append(UInt8((value >> 8) & 0xFF))
            bytes.append(UInt8(value & 0xFF))
        }
        return bytes
    }

    private func makeMatrixReport(pressedPositions: [MatrixPosition]) -> [UInt8] {
        var rows: [UInt8] = [UInt8](repeating: 0, count: 8)
        for position in pressedPositions {
            rows[position.row] |= UInt8(1 << position.col)
        }
        return [0x02, 0x03] + rows
    }

    private func installHandler(
        on transport: MockRawHIDTransport,
        keymapBuffer: [UInt8],
        matrixPositions: @escaping @MainActor () -> [MatrixPosition],
        layerCount: UInt8 = 2
    ) {
        transport.handler = { [keymapBuffer] request in
            // request is padded to 32 bytes
            switch request[0] {
            case 0x11: // VIA_GET_LAYER_COUNT
                let response: [UInt8] = [0x11, layerCount] + [UInt8](repeating: 0, count: 30)
                return .success(response)
            case 0x12: // VIA_KEYMAP_GET_BUFFER
                let offset = Int(request[1]) << 8 | Int(request[2])
                let requested = Int(request[3])
                let end = min(offset + requested, keymapBuffer.count)
                let chunk = offset < keymapBuffer.count ? Array(keymapBuffer[offset..<end]) : []
                var response: [UInt8] = [0x12, request[1], request[2], UInt8(chunk.count)] + chunk
                if response.count < 32 {
                    response.append(contentsOf: [UInt8](repeating: 0, count: 32 - response.count))
                }
                return .success(Array(response.prefix(32)))
            case 0x02 where request[1] == 0x03: // VIA_SWITCH_MATRIX_STATE
                return .success(self.makeMatrixReport(pressedPositions: matrixPositions()))
            default:
                return .failure(.malformedResponse)
            }
        }
    }

    func testRawHIDServiceFetchesVialKeymapOnConnect() async throws {
        let transport = MockRawHIDTransport()
        let service = VialRawHIDService(transport: transport, rows: 8, cols: 7, pollInterval: 0.01)
        installHandler(on: transport, keymapBuffer: makeKeymapBuffer(), matrixPositions: { [] })

        var fetchedKeymap: VialKeymap?
        var statuses: [String] = []
        var connectionStates: [Bool] = []
        service.onKeymapFetched = { fetchedKeymap = $0 }
        service.onStatusChange = { statuses.append($0) }
        service.onConnectionChange = { connected, _ in connectionStates.append(connected) }

        XCTAssertFalse(service.isMonitoring)
        service.setMonitoringEnabled(true)
        XCTAssertTrue(service.isMonitoring)
        XCTAssertEqual(transport.startCount, 1)
        XCTAssertEqual(service.statusText, "Raw HID 待機中")

        transport.simulateConnect(.cornixLP)
        let fetched = await waitUntil(timeout: 2.0) { fetchedKeymap != nil }
        XCTAssertTrue(fetched, "Vial keymap fetch did not complete")
        XCTAssertTrue(service.isDeviceConnected)
        XCTAssertTrue(connectionStates.last ?? false)
        let keymap = try XCTUnwrap(fetchedKeymap)
        XCTAssertEqual(keymap.layerCount, 2)
        XCTAssertEqual(keymap.rows, 8)
        XCTAssertEqual(keymap.cols, 7)
        XCTAssertEqual(keymap.sourceDescription, "Raw HID（Vial 実機から取得）")
        XCTAssertEqual(keymap.rawKeycode(layer: 0, row: 0, col: 0), "KC_A")
        XCTAssertEqual(keymap.rawKeycode(layer: 0, row: 0, col: 1), "KC_2")
        XCTAssertEqual(keymap.rawKeycode(layer: 0, row: 3, col: 3), "MO(1)")
        XCTAssertEqual(keymap.rawKeycode(layer: 0, row: 7, col: 5), "MO(2)")
        XCTAssertEqual(keymap.rawKeycode(layer: 1, row: 0, col: 0), "KC_TRNS")
        XCTAssertEqual(keymap.rawKeycode(layer: 1, row: 0, col: 1), "KC_1")
        // 2 layers * 8 * 7 * 2 = 224 bytes, fetched in 28-byte chunks = 8 requests.
        let bufferRequests = transport.requests.filter { $0[0] == 0x12 }
        XCTAssertEqual(bufferRequests.count, 8)
        XCTAssertTrue(statuses.contains { $0.contains("キーマップ取得済み") })
        XCTAssertTrue(service.statusText.contains("キーマップ取得済み"))
    }

    func testPollingRunsOnlyWhileOverlayActiveAndStopsOnInactive() async throws {
        let transport = MockRawHIDTransport()
        let service = VialRawHIDService(transport: transport, rows: 8, cols: 7, pollInterval: 0.01)
        let mo1 = MatrixPosition(row: 3, col: 3)
        let mo2 = MatrixPosition(row: 7, col: 5)
        var currentPositions: [MatrixPosition] = [mo1, mo2]
        installHandler(on: transport, keymapBuffer: makeKeymapBuffer(), matrixPositions: { currentPositions })

        var fetchedKeymap: VialKeymap?
        var matrixUpdates: [Set<MatrixPosition>] = []
        service.onKeymapFetched = { fetchedKeymap = $0 }
        service.onMatrixUpdate = { matrixUpdates.append($0) }

        service.setMonitoringEnabled(true)
        transport.simulateConnect(.cornixLP)
        let fetched = await waitUntil(timeout: 2.0) { fetchedKeymap != nil }
        XCTAssertTrue(fetched)

        // Even while the overlay is hidden/not polling, the fetch happens once.
        XCTAssertFalse(service.isPollingActive)
        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(transport.requests.filter { $0[0] == 0x02 }.count, 0, "must not poll while hidden")

        service.setPollingActive(true)
        let updated = await waitUntil(timeout: 1.0) { matrixUpdates.contains([mo1, mo2]) }
        XCTAssertTrue(updated)
        XCTAssertEqual(service.lastMatrix, [mo1, mo2])
        XCTAssertGreaterThan(transport.requests.filter { $0[0] == 0x02 }.count, 0)

        // Fade-out/hidden: polling must stop and matrix updates cease.
        service.setPollingActive(false)
        try? await Task.sleep(nanoseconds: 40_000_000)
        let pollsAtStop = transport.requests.filter { $0[0] == 0x02 }.count
        let updatesAtStop = matrixUpdates.count
        currentPositions = [mo1]
        try? await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(
            transport.requests.filter { $0[0] == 0x02 }.count,
            pollsAtStop,
            "no further matrix polls after fade-out/polling stops"
        )
        XCTAssertEqual(matrixUpdates.count, updatesAtStop)

        // Re-showing the overlay resumes polling and picks up the changed matrix.
        service.setPollingActive(true)
        let updatedAgain = await waitUntil(timeout: 1.0) { matrixUpdates.contains([mo1]) }
        XCTAssertTrue(updatedAgain)
    }

    func testDisablingMonitoringClosesTransportImmediately() async throws {
        let transport = MockRawHIDTransport()
        let service = VialRawHIDService(transport: transport, rows: 8, cols: 7, pollInterval: 0.01)
        installHandler(on: transport, keymapBuffer: makeKeymapBuffer(), matrixPositions: { [] })
        var fetchedKeymap: VialKeymap?
        var connectionStates: [Bool] = []
        var matrixUpdates: [Set<MatrixPosition>] = []
        service.onKeymapFetched = { fetchedKeymap = $0 }
        service.onConnectionChange = { connected, _ in connectionStates.append(connected) }
        service.onMatrixUpdate = { matrixUpdates.append($0) }

        service.setMonitoringEnabled(true)
        transport.simulateConnect(.cornixLP)
        let fetched = await waitUntil(timeout: 2.0) { fetchedKeymap != nil }
        XCTAssertTrue(fetched)
        service.setPollingActive(true)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(service.isDeviceConnected)

        // Turning Cornix HID monitoring OFF closes the Raw HID manager/device handles.
        service.setMonitoringEnabled(false)
        XCTAssertEqual(transport.stopCount, 1, "Raw HID transport must be closed immediately")
        XCTAssertFalse(transport.isMonitoring)
        XCTAssertFalse(service.isMonitoring)
        XCTAssertFalse(service.isDeviceConnected)
        XCTAssertFalse(service.isPollingActive)
        XCTAssertTrue(connectionStates.contains(false))
        XCTAssertEqual(matrixUpdates.last, Set<MatrixPosition>())
        XCTAssertTrue(service.statusText.contains("手動レイヤー"))

        // No background polling occurs while monitoring is OFF.
        let requestCount = transport.requests.count
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(transport.requests.count, requestCount)

        // Re-enabling starts the transport again; connection can be re-established.
        service.setMonitoringEnabled(true)
        XCTAssertEqual(transport.startCount, 2)
        XCTAssertTrue(service.isMonitoring)
        fetchedKeymap = nil
        transport.simulateConnect(.cornixLP)
        let fetchedAgain = await waitUntil(timeout: 2.0) { fetchedKeymap != nil }
        XCTAssertTrue(fetchedAgain)
    }

    func testPendingPollRequestIsFailedWhenMonitoringClosed() async {
        let transport = MockRawHIDTransport()
        let service = VialRawHIDService(transport: transport, rows: 8, cols: 7, pollInterval: 0.01)
        // Layer count only; keymap fetch intentionally left unanswered to test close during pending request.
        transport.handler = { request in
            if request[0] == 0x11 {
                return .success([0x11, 2] + [UInt8](repeating: 0, count: 30))
            }
            return .failure(.malformedResponse)
        }
        service.setMonitoringEnabled(true)
        transport.simulateConnect(.cornixLP)
        try? await Task.sleep(nanoseconds: 30_000_000)
        service.setMonitoringEnabled(false)
        XCTAssertEqual(transport.stopCount, 1)
        XCTAssertFalse(service.isMonitoring)
        XCTAssertFalse(transport.isDeviceOpen)
    }

    func testKeymapFetchFailureKeepsServiceAliveForMatrixPolling() async {
        let transport = MockRawHIDTransport()
        let service = VialRawHIDService(transport: transport, rows: 8, cols: 7, pollInterval: 0.01)
        transport.handler = { request in
            if request[0] == 0x11 {
                return .failure(.timeout)
            }
            if request[0] == 0x02 {
                return .success([0x02, 0x03] + [UInt8](repeating: 0, count: 8))
            }
            return .failure(.malformedResponse)
        }
        var statuses: [String] = []
        var matrixUpdates = 0
        service.onStatusChange = { statuses.append($0) }
        service.onMatrixUpdate = { _ in matrixUpdates += 1 }
        service.setMonitoringEnabled(true)
        transport.simulateConnect(.cornixLP)
        let failed = await waitUntil(timeout: 1.0) {
            statuses.contains { $0.contains("キーマップ取得失敗") }
        }
        XCTAssertTrue(failed)
        XCTAssertTrue(service.isDeviceConnected)
        service.setPollingActive(true)
        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertTrue(transport.requests.contains { $0[0] == 0x02 }, "matrix polling should still work when keymap fetch failed")
        service.setMonitoringEnabled(false)
    }

    func testTransportStartFailureIsReportedAndCanRetry() {
        let transport = MockRawHIDTransport()
        let failure = "Raw HID を開けませんでした (0xE00002C5（他プロセスが排他使用中）)"
        transport.startFailureStatus = failure
        let service = VialRawHIDService(transport: transport, rows: 8, cols: 7)
        var statuses: [String] = []
        var connectionStates: [Bool] = []
        service.onStatusChange = { statuses.append($0) }
        service.onConnectionChange = { connected, _ in connectionStates.append(connected) }

        service.setMonitoringEnabled(true)
        XCTAssertFalse(service.isMonitoring)
        XCTAssertFalse(transport.isMonitoring)
        XCTAssertEqual(service.statusText, failure)
        XCTAssertTrue(statuses.contains(failure))
        XCTAssertEqual(connectionStates.last, false)
        XCTAssertEqual(transport.startCount, 1)

        // The failed start can be retried once the device becomes available.
        transport.startFailureStatus = nil
        service.setMonitoringEnabled(true)
        XCTAssertTrue(service.isMonitoring)
        XCTAssertTrue(transport.isMonitoring)
        XCTAssertEqual(service.statusText, "Raw HID 待機中")
        XCTAssertEqual(transport.startCount, 2)
        service.setMonitoringEnabled(false)
    }
}
