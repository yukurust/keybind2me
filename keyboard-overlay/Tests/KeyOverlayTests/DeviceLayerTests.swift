import XCTest
@testable import KeyOverlayCore

final class DeviceLayerTests: XCTestCase {
    private let cornixPreset: KeyLayoutPreset = {
        // swiftlint:disable:next force_try
        try! LayoutPresetStore.loadBundled(.cornixLP42)
    }()

    private func makeCornixResolver() throws -> VialLayerResolver {
        let keymap = try XCTUnwrap(VialKeymap.fromPreset(cornixPreset))
        return VialLayerResolver(keymap: keymap)
    }

    // MARK: - Device layout matching

    func testDeviceMatcherRecognizesMagicAndCornix() {
        XCTAssertEqual(DeviceLayoutMatcher.match(.builtInMagicKeyboard), .magicKeyboardJIS)
        let externalMagic = HIDDeviceInfo(
            vendorID: 0x05AC, productID: 0x0267, productName: "Magic Keyboard", transport: "USB"
        )
        XCTAssertEqual(DeviceLayoutMatcher.match(externalMagic), .magicKeyboardJIS)
        let externalMagicBT = HIDDeviceInfo(
            vendorID: 0x004C, productID: 0x0001, productName: "Magic Keyboard", transport: "Bluetooth"
        )
        XCTAssertEqual(DeviceLayoutMatcher.match(externalMagicBT), .magicKeyboardJIS)
        let builtInGeneric = HIDDeviceInfo(
            vendorID: 0x05AC, productID: 0x9999, productName: "Apple Internal Keyboard / Trackpad", isBuiltIn: true
        )
        XCTAssertEqual(DeviceLayoutMatcher.match(builtInGeneric), .magicKeyboardJIS)
        XCTAssertEqual(DeviceLayoutMatcher.match(.cornixLP), .cornixLP42)
        // Cornix BLE device may expose vendorID/productID 0 or Apple's Bluetooth vendor ID.
        let cornixBLE = HIDDeviceInfo(vendorID: 0, productID: 0, productName: "Cornix LP", transport: "Bluetooth")
        XCTAssertEqual(DeviceLayoutMatcher.match(cornixBLE), .cornixLP42)
        let cornixByIDs = HIDDeviceInfo(vendorID: 0x4C4B, productID: 0x4643, productName: "Keyboard")
        XCTAssertEqual(DeviceLayoutMatcher.match(cornixByIDs), .cornixLP42)

        // Karabiner's virtual keyboard hides which physical keyboard was used;
        // automatic detection must not treat it as a Magic Keyboard.
        let virtualKeyboard = HIDDeviceInfo(
            vendorID: 0x05AC,
            productID: 0x024F,
            productName: "Karabiner DriverKit VirtualHIDKeyboard 1.8.0",
            manufacturer: "pqrs.org"
        )
        XCTAssertTrue(virtualKeyboard.isKarabinerVirtualKeyboard)
        XCTAssertNil(DeviceLayoutMatcher.match(virtualKeyboard))
    }

    func testUnknownDeviceDoesNotOverrideLayout() {
        let unknown = HIDDeviceInfo(vendorID: 0x3434, productID: 0x0123, productName: "Keychron K3")
        XCTAssertNil(DeviceLayoutMatcher.match(unknown))
        XCTAssertEqual(
            DeviceLayoutMatcher.resolveLayout(selection: .automatic, device: unknown, current: .cornixLP42),
            .cornixLP42
        )
        XCTAssertEqual(
            DeviceLayoutMatcher.resolveLayout(selection: .automatic, device: unknown, current: .magicKeyboardJIS),
            .magicKeyboardJIS
        )
        XCTAssertEqual(
            DeviceLayoutMatcher.resolveLayout(selection: .automatic, device: .cornixLP, current: .magicKeyboardJIS),
            .cornixLP42
        )
        let mouse = HIDDeviceInfo(vendorID: 0x05AC, productID: 0x030D, productName: "Magic Mouse")
        XCTAssertNil(DeviceLayoutMatcher.match(mouse))
    }

    func testManualLayoutSelectionOverridesDeviceMatcher() {
        XCTAssertEqual(
            DeviceLayoutMatcher.resolveLayout(selection: .magicKeyboardJIS, device: .cornixLP, current: .cornixLP42),
            .magicKeyboardJIS
        )
        XCTAssertEqual(
            DeviceLayoutMatcher.resolveLayout(selection: .cornixLP42, device: .builtInMagicKeyboard, current: .magicKeyboardJIS),
            .cornixLP42
        )
        XCTAssertEqual(LayoutSelection.automatic.presetID, nil)
        XCTAssertEqual(LayoutSelection.magicKeyboardJIS.presetID, .magicKeyboardJIS)
        XCTAssertEqual(LayoutSelection.cornixLP42.presetID, .cornixLP42)
    }

    // MARK: - Cornix layer state

    func testManualLayerModeWhenMonitoringOffOrRawUnavailable() throws {
        let resolver = try makeCornixResolver()
        var state = CornixLayerState(
            monitoringEnabled: false,
            rawHIDConnected: false,
            fallbackFnLayerEnabled: true,
            manualLayerIndex: 2,
            layerCount: 3
        )
        var status = state.effectiveLayer(resolver: resolver)
        XCTAssertEqual(status.index, 2)
        XCTAssertEqual(status.source, .manual)
        XCTAssertEqual(status.name, "Nav")

        // Monitoring ON but Raw HID not connected: manual layer is still the fallback.
        state.setMonitoringEnabled(true)
        status = state.effectiveLayer(resolver: resolver)
        XCTAssertEqual(status.index, 2)
        XCTAssertEqual(status.source, .manual)

        // Selecting / stepping layers wraps and clamps.
        state.selectManualLayer(0)
        XCTAssertEqual(state.effectiveLayer(resolver: resolver).index, 0)
        state.previousManualLayer()
        XCTAssertEqual(state.manualLayerIndex, 2)
        state.nextManualLayer()
        XCTAssertEqual(state.manualLayerIndex, 0)
        state.selectManualLayer(99)
        XCTAssertEqual(state.manualLayerIndex, 2)
        state.selectManualLayer(-5)
        XCTAssertEqual(state.manualLayerIndex, 0)
        state.setLayerCount(2)
        XCTAssertEqual(state.manualLayerIndex, 0)
        state.selectManualLayer(5)
        XCTAssertEqual(state.manualLayerIndex, 1)
    }

    func testFallbackF13ToF19OnlyWhenRawHIDUnavailable() throws {
        let resolver = try makeCornixResolver()
        var state = CornixLayerState(
            monitoringEnabled: true,
            rawHIDConnected: false,
            fallbackFnLayerEnabled: true,
            manualLayerIndex: 0,
            layerCount: 3
        )
        XCTAssertTrue(state.handleFallbackHIDEvent(usage: 0x68, isDown: true)) // F13 → layer 1
        XCTAssertFalse(state.handleFallbackHIDEvent(usage: 0x14, isDown: true)) // Q is not a fallback key
        var status = state.effectiveLayer(resolver: resolver)
        XCTAssertEqual(status.index, 1)
        XCTAssertEqual(status.source, .fnKeyFallback)
        XCTAssertEqual(status.name, "Symbols")

        _ = state.handleFallbackHIDEvent(usage: 0x69, isDown: true) // F14 → layer 2
        status = state.effectiveLayer(resolver: resolver)
        XCTAssertEqual(status.index, 2)
        XCTAssertEqual(status.name, "Nav")

        // F19 maps to layer 7 but is clamped to available layers (3 layers → index 2).
        state.handleFallbackHIDEvent(usage: 0x69, isDown: false)
        state.handleFallbackHIDEvent(usage: 0x68, isDown: false)
        _ = state.handleFallbackHIDEvent(usage: 0x6E, isDown: true) // F19
        XCTAssertEqual(state.effectiveLayer(resolver: resolver).index, 2)

        // Release returns to manual layer.
        state.selectManualLayer(1)
        _ = state.handleFallbackHIDEvent(usage: 0x6E, isDown: false)
        status = state.effectiveLayer(resolver: resolver)
        XCTAssertEqual(status.index, 1)
        XCTAssertEqual(status.source, .manual)

        // Option OFF disables the fallback entirely.
        state.fallbackFnLayerEnabled = false
        _ = state.handleFallbackHIDEvent(usage: 0x68, isDown: true)
        status = state.effectiveLayer(resolver: resolver)
        XCTAssertEqual(status.index, 1)
        XCTAssertEqual(status.source, .manual)
        _ = state.handleFallbackHIDEvent(usage: 0x68, isDown: false)
    }

    func testMonitoringOffForcesManualModeIgnoringFallbackKeys() throws {
        let resolver = try makeCornixResolver()
        var state = CornixLayerState(
            monitoringEnabled: false,
            rawHIDConnected: false,
            fallbackFnLayerEnabled: true,
            manualLayerIndex: 1,
            layerCount: 3
        )
        _ = state.handleFallbackHIDEvent(usage: 0x68, isDown: true)
        let status = state.effectiveLayer(resolver: resolver)
        XCTAssertEqual(status.index, 1)
        XCTAssertEqual(status.source, .manual)
    }

    func testRawHIDHeldPositionsResolveActiveLayerAndSources() throws {
        let resolver = try makeCornixResolver()
        var state = CornixLayerState(
            monitoringEnabled: true,
            rawHIDConnected: true,
            fallbackFnLayerEnabled: true,
            manualLayerIndex: 0,
            layerCount: 3
        )
        let mo1 = MatrixPosition(row: 3, col: 3)
        let mo2 = MatrixPosition(row: 7, col: 5)
        var status = state.effectiveLayer(resolver: resolver)
        XCTAssertEqual(status.index, 0)
        XCTAssertEqual(status.source, .base)

        state.updateRawMatrix([mo1])
        status = state.effectiveLayer(resolver: resolver)
        XCTAssertEqual(status.index, 1)
        XCTAssertEqual(status.source, .rawHID)
        XCTAssertEqual(status.name, "Symbols")
        XCTAssertEqual(
            state.layerHoldSourcePositions(resolver: resolver, activeLayer: 1),
            [mo1]
        )

        state.updateRawMatrix([mo1, mo2])
        status = state.effectiveLayer(resolver: resolver)
        XCTAssertEqual(status.index, 2)
        XCTAssertEqual(status.source, .rawHID)
        XCTAssertEqual(status.name, "Nav")
        XCTAssertEqual(
            state.layerHoldSourcePositions(resolver: resolver, activeLayer: 2),
            [mo1, mo2]
        )

        state.updateRawMatrix([])
        XCTAssertEqual(state.effectiveLayer(resolver: resolver).index, 0)
        XCTAssertTrue(state.layerHoldSourcePositions(resolver: resolver, activeLayer: 0).isEmpty)
    }

    func testSettingMonitoringOffClearsRawStateAndDisconnectClearsPositions() throws {
        let resolver = try makeCornixResolver()
        var state = CornixLayerState(
            monitoringEnabled: true,
            rawHIDConnected: true,
            rawHeldPositions: [MatrixPosition(row: 3, col: 3)],
            fallbackFnLayerEnabled: true,
            manualLayerIndex: 2,
            layerCount: 3
        )
        XCTAssertEqual(state.effectiveLayer(resolver: resolver).index, 1)
        state.setRawHIDConnected(false)
        XCTAssertTrue(state.rawHeldPositions.isEmpty)
        XCTAssertEqual(state.effectiveLayer(resolver: resolver).index, 2)
        XCTAssertEqual(state.effectiveLayer(resolver: resolver).source, .manual)

        state.setRawHIDConnected(true)
        state.updateRawMatrix([MatrixPosition(row: 3, col: 3)])
        XCTAssertEqual(state.effectiveLayer(resolver: resolver).index, 1)
        state.setMonitoringEnabled(false)
        XCTAssertFalse(state.rawHIDConnected)
        XCTAssertTrue(state.rawHeldPositions.isEmpty)
        XCTAssertEqual(state.effectiveLayer(resolver: resolver).index, 2)
        XCTAssertEqual(state.effectiveLayer(resolver: resolver).source, .manual)
        // updateRawMatrix is ignored while monitoring is off.
        state.updateRawMatrix([MatrixPosition(row: 3, col: 3)])
        XCTAssertTrue(state.rawHeldPositions.isEmpty)
    }
}
