import XCTest
@testable import KeyOverlayCore

/// End-to-end AppModel tests that drive the same input callbacks the real HID
/// managers invoke, without touching real hardware, TCC, or the user's settings.
@MainActor
final class AppModelTests: XCTestCase {
    private func makeModel(
        defaults: UserDefaults,
        monitor: NoopKeyboardMonitor,
        scheduler: ManualFadeScheduler,
        transport: MockRawHIDTransport = MockRawHIDTransport(),
        sourceProbeDelay: TimeInterval = 0.01,
        cornixCounter: MockCornixKeyboardReportCounter = MockCornixKeyboardReportCounter()
    ) -> AppModel {
        AppModel(
            defaults: defaults,
            permission: StaticInputMonitoringPermission(status: .granted),
            keyboardMonitor: monitor,
            rawHIDTransport: transport,
            fadeScheduler: scheduler,
            karabinerFileURL: nil,
            sourceProbeDelay: sourceProbeDelay,
            cornixReportCounter: cornixCounter
        )
    }

    private func keyEvent(usage: UInt32, isDown: Bool, device: HIDDeviceInfo = .builtInMagicKeyboard) -> KeyboardHIDEvent {
        KeyboardHIDEvent(
            device: device,
            usagePage: 0x07,
            usage: usage,
            value: isDown ? 1 : 0,
            isDown: isDown
        )
    }

    // MARK: - Magic Keyboard pipeline

    func testMagicKeyboardShiftLabelsFadeAndPositionAdjustment() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let scheduler = ManualFadeScheduler()
        let model = makeModel(defaults: defaults, monitor: monitor, scheduler: scheduler)
        defer { model.stop() }
        model.layoutSelection = .magicKeyboardJIS
        model.start()

        XCTAssertFalse(model.isOverlayShown)
        XCTAssertEqual(model.keyPresentation(for: "2")?.mainLabel, "2")

        // Shift down fades the overlay in without stealing focus and switches labels.
        monitor.onEvent?(keyEvent(usage: 0xE1, isDown: true))
        XCTAssertTrue(model.isOverlayShown)
        XCTAssertEqual(model.keyPresentation(for: "lshift")?.isPressed, true)
        XCTAssertEqual(model.keyPresentation(for: "2")?.mainLabel, "\"")
        XCTAssertEqual(model.keyPresentation(for: "1")?.mainLabel, "!")
        XCTAssertEqual(model.keyPresentation(for: "at")?.mainLabel, "`")
        XCTAssertEqual(model.keyPresentation(for: "lbracket")?.mainLabel, "{")
        XCTAssertEqual(model.keyPresentation(for: "yen")?.mainLabel, "|")
        XCTAssertEqual(scheduler.pendingCount, 0, "held key keeps the overlay visible")

        monitor.onEvent?(keyEvent(usage: 0x1F, isDown: true))
        monitor.onEvent?(keyEvent(usage: 0x1F, isDown: false))
        XCTAssertEqual(scheduler.pendingCount, 0, "Shift is still held")

        monitor.onEvent?(keyEvent(usage: 0xE1, isDown: false))
        XCTAssertEqual(scheduler.pendingCount, 1)
        XCTAssertEqual(scheduler.scheduledDelays.last ?? 0, 1.4, accuracy: 0.0001)
        XCTAssertEqual(model.keyPresentation(for: "2")?.mainLabel, "2")
        scheduler.fireAll()
        XCTAssertFalse(model.isOverlayShown)

        // Fade-out delay is configurable and persisted.
        model.setFadeOutDelay(2.0)
        XCTAssertEqual(model.fadeOutDelay, 2.0, accuracy: 0.0001)
        XCTAssertEqual(defaults.double(forKey: SettingsKey.fadeOutDelay), 2.0, accuracy: 0.0001)

        // Position adjustment forces visibility and resumes normal fading when locked.
        model.positionAdjustmentEnabled = true
        XCTAssertTrue(model.isOverlayShown)
        XCTAssertEqual(scheduler.pendingCount, 0)
        model.positionAdjustmentEnabled = false
        XCTAssertEqual(scheduler.pendingCount, 1)
        scheduler.fireAll()
        XCTAssertFalse(model.isOverlayShown)
    }

    func testAutomaticLayoutSwitchesWithHIDDeviceAndManualSelectionOverrides() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let model = makeModel(defaults: defaults, monitor: monitor, scheduler: ManualFadeScheduler())
        defer { model.stop() }
        model.start()
        XCTAssertEqual(model.layoutSelection, .automatic)
        XCTAssertEqual(model.activeLayoutID, .magicKeyboardJIS)

        monitor.onEvent?(keyEvent(usage: 0x04, isDown: true, device: .cornixLP))
        XCTAssertEqual(model.activeLayoutID, .cornixLP42)
        XCTAssertEqual(model.activeDeviceName, "Cornix LP")
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: false, device: .cornixLP))

        monitor.onEvent?(keyEvent(usage: 0x04, isDown: true, device: .builtInMagicKeyboard))
        XCTAssertEqual(model.activeLayoutID, .magicKeyboardJIS)
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: false, device: .builtInMagicKeyboard))

        // Manual selection wins over incoming device identity.
        model.layoutSelection = .cornixLP42
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: true, device: .builtInMagicKeyboard))
        XCTAssertEqual(model.activeLayoutID, .cornixLP42)
    }

    // MARK: - Karabiner integration

    func testKarabinerHoldLayerVariableUpdatesWholeKeyboardAndReleases() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let model = makeModel(defaults: defaults, monitor: monitor, scheduler: ManualFadeScheduler())
        defer { model.stop() }
        let config = try KarabinerParser.parse(data: Data(Self.karabinerLayerFixture.utf8))
        model.layoutSelection = .magicKeyboardJIS
        model.applyKarabinerConfig(config)
        model.start()

        XCTAssertEqual(model.keyPresentation(for: "h")?.mainLabel, "H")
        // The hold-layer key advertises its destination layer before it is pressed.
        XCTAssertEqual(model.keyPresentation(for: "space")?.sublabel, "L2")

        // Spacebar with to_if_alone + set_variable shows Space + L2 badge and activates layer 2.
        monitor.onEvent?(keyEvent(usage: 0x2C, isDown: true))
        XCTAssertEqual(model.layerStatus.index, 2)
        XCTAssertEqual(model.layerStatus.source, .karabiner)
        XCTAssertEqual(model.keyPresentation(for: "space")?.mainLabel, "Space")
        XCTAssertEqual(model.keyPresentation(for: "space")?.sublabel, "L2")
        XCTAssertEqual(model.keyPresentation(for: "space")?.isPressed, true)
        XCTAssertEqual(model.keyPresentation(for: "space")?.isLayerActiveSource, true)
        XCTAssertEqual(model.keyPresentation(for: "h")?.mainLabel, "←")

        monitor.onEvent?(keyEvent(usage: 0x2C, isDown: false))
        XCTAssertEqual(model.layerStatus.index, 0)
        XCTAssertEqual(model.keyPresentation(for: "h")?.mainLabel, "H")
        XCTAssertEqual(model.keyPresentation(for: "space")?.isPressed, false)
    }

    // MARK: - Cornix LP layer modes

    func testCornixFallbackLayersManualLayersAndHIDMonitoringToggle() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let transport = MockRawHIDTransport()
        let model = makeModel(
            defaults: defaults,
            monitor: monitor,
            scheduler: ManualFadeScheduler(),
            transport: transport
        )
        defer { model.stop() }
        model.layoutSelection = .cornixLP42
        model.start()

        // Raw HID monitoring starts by default, but the device is not connected yet.
        XCTAssertTrue(transport.isMonitoring)
        XCTAssertEqual(transport.startCount, 1)
        XCTAssertFalse(model.rawHIDConnected)
        XCTAssertEqual(model.layerStatus.source, .manual)

        // Without Raw HID, F13–F19 act as hold-layer keys for layers 1–7.
        monitor.onEvent?(keyEvent(usage: 0x68, isDown: true)) // F13 -> layer 1
        XCTAssertEqual(model.layerStatus.index, 1)
        XCTAssertEqual(model.layerStatus.source, .fnKeyFallback)
        XCTAssertEqual(model.keyPresentation(for: "L01")?.mainLabel, "1")
        monitor.onEvent?(keyEvent(usage: 0x68, isDown: false))
        XCTAssertEqual(model.layerStatus.index, 0)
        XCTAssertEqual(model.layerStatus.source, .manual)

        // Manual layer selection works independently of Raw HID.
        model.selectManualLayer(2)
        XCTAssertEqual(model.layerStatus.index, 2)
        XCTAssertEqual(model.keyPresentation(for: "R10")?.mainLabel, "←")

        // Turning Cornix HID monitoring OFF releases Raw HID handles immediately.
        model.cornixHIDMonitoringEnabled = false
        XCTAssertFalse(model.rawHIDConnected)
        XCTAssertFalse(model.rawHIDService.isMonitoring)
        XCTAssertFalse(model.rawHIDService.isPollingActive)
        XCTAssertFalse(transport.isMonitoring)
        XCTAssertEqual(transport.stopCount, 1)
        XCTAssertTrue(model.rawHIDStatusText.contains("手動レイヤー"))

        // Fallback keys are ignored while monitoring is OFF.
        monitor.onEvent?(keyEvent(usage: 0x69, isDown: true)) // F14 -> would be layer 2
        XCTAssertEqual(model.layerStatus.index, 2)
        XCTAssertEqual(model.layerStatus.source, .manual)
        monitor.onEvent?(keyEvent(usage: 0x69, isDown: false))

        // Turning it back ON restarts the dedicated Raw HID transport.
        model.cornixHIDMonitoringEnabled = true
        XCTAssertEqual(transport.startCount, 2)
        XCTAssertTrue(transport.isMonitoring)
    }

    // MARK: - Vial keymap loading

    func testVialKeymapLoadPersistsAndRestoresBundledPreset() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let model = makeModel(defaults: defaults, monitor: monitor, scheduler: ManualFadeScheduler())
        defer { model.stop() }
        model.layoutSelection = .cornixLP42
        model.start()

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyOverlayVialTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let vilURL = directory.appendingPathComponent("cornix.vil")
        let contents = """
        {
          "layer_names": ["Base", "Fn"],
          "layout": [
            [["KC_Q", "KC_W"], ["KC_A", "KC_B"]],
            [["KC_1", "KC_TRNS"], ["KC_TRNS", "KC_TRNS"]]
          ]
        }
        """
        try Data(contents.utf8).write(to: vilURL)

        try model.loadVialKeymap(from: vilURL)
        XCTAssertEqual(model.layerCount, 2)
        XCTAssertTrue(model.vialSourceText.contains("cornix.vil"))
        XCTAssertEqual(defaults.string(forKey: SettingsKey.vialKeymapPath), vilURL.path)

        model.selectManualLayer(1)
        XCTAssertEqual(model.layerStatus.index, 1)
        XCTAssertEqual(model.keyPresentation(for: "L00")?.mainLabel, "1")
        // KC_TRNS on layer 1 falls back to KC_W on layer 0.
        XCTAssertEqual(model.keyPresentation(for: "L01")?.mainLabel, "W")

        model.restoreBundledVialKeymap()
        XCTAssertEqual(model.layerCount, 3)
        XCTAssertEqual(model.vialSourceText, "内蔵プリセット")
        XCTAssertNil(defaults.string(forKey: SettingsKey.vialKeymapPath))
    }

    func testRestartInputMonitoringReopensKeyboardAndRawHIDManagers() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let transport = MockRawHIDTransport()
        let model = makeModel(
            defaults: defaults,
            monitor: monitor,
            scheduler: ManualFadeScheduler(),
            transport: transport
        )
        defer { model.stop() }
        model.layoutSelection = .cornixLP42
        model.start()
        XCTAssertEqual(monitor.startCount, 1)
        XCTAssertEqual(transport.startCount, 1)

        model.restartInputMonitoring()
        XCTAssertEqual(monitor.stopCount, 1)
        XCTAssertEqual(monitor.startCount, 2)
        XCTAssertEqual(transport.stopCount, 1)
        XCTAssertEqual(transport.startCount, 2)
        XCTAssertTrue(model.hidMonitorStatusText.contains("入力監視"))
    }

    // MARK: - Cornix auto detection behind Karabiner's virtual keyboard

    private static let virtualKeyboard = HIDDeviceInfo(
        vendorID: 0x05AC,
        productID: 0x024F,
        productName: "Karabiner DriverKit VirtualHIDKeyboard 1.8.0",
        manufacturer: "pqrs.org"
    )

    func testAutomaticCornixDetectionUsesRawHIDMatrixBehindVirtualKeyboard() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let transport = MockRawHIDTransport()
        let model = makeModel(
            defaults: defaults,
            monitor: monitor,
            scheduler: ManualFadeScheduler(),
            transport: transport,
            sourceProbeDelay: 0.03
        )
        defer { model.stop() }
        model.start()
        transport.handler = { _ in .failure(.malformedResponse) }
        transport.simulateConnect(.cornixLP)
        XCTAssertTrue(model.rawHIDConnected)
        XCTAssertEqual(model.layoutSelection, .automatic)
        XCTAssertEqual(model.activeLayoutID, .magicKeyboardJIS)

        // A Cornix key press is delivered through Karabiner's virtual keyboard;
        // the virtual device alone must not decide the layout.
        monitor.onEvent?(keyEvent(usage: 0x14, isDown: true, device: Self.virtualKeyboard))
        XCTAssertEqual(model.activeLayoutID, .magicKeyboardJIS)

        // A non-empty Cornix Raw HID matrix proves the source was Cornix LP.
        model.handleRawMatrixUpdate([MatrixPosition(row: 0, col: 1)]) // L01 KC_Q
        XCTAssertEqual(model.activeLayoutID, .cornixLP42)
        XCTAssertEqual(model.keyPresentation(for: "L01")?.mainLabel, "Q")
        XCTAssertEqual(model.keyPresentation(for: "L01")?.isPressed, true)

        model.handleRawMatrixUpdate([])
        monitor.onEvent?(keyEvent(usage: 0x14, isDown: false, device: Self.virtualKeyboard))

        // Typing on another keyboard while Cornix is active (automatic mode) and
        // the Cornix matrix stays empty falls back to Magic after the probe.
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: true, device: Self.virtualKeyboard))
        XCTAssertEqual(model.activeLayoutID, .cornixLP42)
        try? await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(model.activeLayoutID, .magicKeyboardJIS)
        XCTAssertEqual(model.keyPresentation(for: "a")?.mainLabel, "A")
        XCTAssertEqual(model.keyPresentation(for: "a")?.isPressed, true)
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: false, device: Self.virtualKeyboard))
    }

    func testManualLayoutSelectionIsNotOverriddenByRawHIDMatrixOrProbe() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let transport = MockRawHIDTransport()
        let model = makeModel(
            defaults: defaults,
            monitor: monitor,
            scheduler: ManualFadeScheduler(),
            transport: transport,
            sourceProbeDelay: 0.02
        )
        defer { model.stop() }
        model.layoutSelection = .magicKeyboardJIS
        model.start()
        transport.handler = { _ in .failure(.malformedResponse) }
        transport.simulateConnect(.cornixLP)

        model.handleRawMatrixUpdate([MatrixPosition(row: 0, col: 1)])
        XCTAssertEqual(model.activeLayoutID, .magicKeyboardJIS)

        model.layoutSelection = .cornixLP42
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: true, device: Self.virtualKeyboard))
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(model.activeLayoutID, .cornixLP42)
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: false, device: Self.virtualKeyboard))
    }

    func testHeadmouseRawHIDExclusiveUsesCornixBLEKeyboardReportCounter() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let transport = MockRawHIDTransport()
        transport.startFailureStatus =
            "Raw HID を開けませんでした (0xE00002C5（他プロセスが排他使用中） / 排他クライアント: pid 15763, Headmouse)"
        let counter = MockCornixKeyboardReportCounter(
            sample: CornixReportCounterSample(serviceID: 7, reportCount: 100)
        )
        let model = makeModel(
            defaults: defaults,
            monitor: monitor,
            scheduler: ManualFadeScheduler(),
            transport: transport,
            cornixCounter: counter
        )
        defer { model.stop() }
        model.layoutSelection = .automatic
        model.start()
        // Headmouse owns Raw HID: KeyOverlay cannot open it at all.
        XCTAssertFalse(model.rawHIDConnected)
        XCTAssertTrue(model.rawHIDStatusText.contains("0xE00002C5"))
        XCTAssertTrue(model.rawHIDStatusText.contains("Headmouse"))

        // Magic Keyboard typing: Cornix BLE keyboard report count is unchanged.
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: true, device: Self.virtualKeyboard))
        XCTAssertEqual(model.activeLayoutID, .magicKeyboardJIS)
        XCTAssertEqual(model.keyPresentation(for: "a")?.isPressed, true)
        XCTAssertTrue(model.keyboardSourceStatusText.contains("Magic Keyboard"))
        XCTAssertTrue(model.lastKeyboardInputDiagnosticsText.contains("Magic Keyboard"))
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: false, device: Self.virtualKeyboard))

        // Cornix LP typing: BTLEServer increments the Cornix keyboard report
        // counter even though both Karabiner and Headmouse hold exclusive HID handles.
        counter.sampleValue = CornixReportCounterSample(serviceID: 7, reportCount: 102)
        monitor.onEvent?(keyEvent(usage: 0x14, isDown: true, device: Self.virtualKeyboard)) // Q
        XCTAssertEqual(model.activeLayoutID, .cornixLP42)
        XCTAssertEqual(model.keyPresentation(for: "L01")?.mainLabel, "Q")
        XCTAssertEqual(model.keyPresentation(for: "L01")?.isPressed, true)
        XCTAssertTrue(model.keyboardSourceStatusText.contains("Cornix LP"))
        XCTAssertTrue(model.lastKeyboardInputDiagnosticsText.contains("Cornix LP"))
        XCTAssertTrue(model.lastKeyboardInputDiagnosticsText.contains("Q"))
        XCTAssertTrue(model.cornixReportDiagnosticsText.contains("102"))

        counter.sampleValue = CornixReportCounterSample(serviceID: 7, reportCount: 103)
        monitor.onEvent?(keyEvent(usage: 0x14, isDown: false, device: Self.virtualKeyboard))
        XCTAssertEqual(model.activeLayoutID, .cornixLP42)

        // Next key from Magic: after the tiny attribution window, counter is
        // unchanged, so the layout switches back to Magic Keyboard.
        try? await Task.sleep(nanoseconds: 35_000_000)
        monitor.onEvent?(keyEvent(usage: 0x16, isDown: true, device: Self.virtualKeyboard)) // S
        XCTAssertEqual(model.activeLayoutID, .magicKeyboardJIS)
        XCTAssertEqual(model.keyPresentation(for: "s")?.isPressed, true)
        XCTAssertTrue(model.keyboardSourceStatusText.contains("Magic Keyboard"))
        monitor.onEvent?(keyEvent(usage: 0x16, isDown: false, device: Self.virtualKeyboard))
    }

    func testManualLayoutSelectionIsNotChangedByBLEKeyboardReportCounter() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let counter = MockCornixKeyboardReportCounter(
            sample: CornixReportCounterSample(serviceID: 3, reportCount: 10)
        )
        let model = makeModel(
            defaults: defaults,
            monitor: monitor,
            scheduler: ManualFadeScheduler(),
            cornixCounter: counter
        )
        defer { model.stop() }
        model.layoutSelection = .magicKeyboardJIS
        model.start()

        counter.sampleValue = CornixReportCounterSample(serviceID: 3, reportCount: 11)
        monitor.onEvent?(keyEvent(usage: 0x14, isDown: true, device: Self.virtualKeyboard))
        XCTAssertEqual(model.activeLayoutID, .magicKeyboardJIS)
        XCTAssertTrue(model.keyboardSourceStatusText.contains("Cornix LP"))
        monitor.onEvent?(keyEvent(usage: 0x14, isDown: false, device: Self.virtualKeyboard))

        model.layoutSelection = .cornixLP42
        try? await Task.sleep(nanoseconds: 35_000_000)
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: true, device: Self.virtualKeyboard))
        XCTAssertEqual(model.activeLayoutID, .cornixLP42)
        XCTAssertTrue(model.keyboardSourceStatusText.contains("Magic Keyboard"))
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: false, device: Self.virtualKeyboard))
    }

    private static let karabinerLayerFixture = """
    {
      "profiles": [
        {
          "name": "Layer test",
          "selected": true,
          "complex_modifications": {
            "rules": [
              {
                "description": "Hold layer",
                "manipulators": [
                  {
                    "type": "basic",
                    "from": { "key_code": "spacebar", "modifiers": { "optional": ["any"] } },
                    "to": [ { "set_variable": { "name": "test_layer", "value": 2 } } ],
                    "to_if_alone": [ { "key_code": "spacebar" } ],
                    "to_after_key_up": [ { "set_variable": { "name": "test_layer", "value": 0 } } ]
                  },
                  {
                    "type": "basic",
                    "from": { "key_code": "h", "modifiers": { "optional": ["any"] } },
                    "to": [ { "key_code": "left_arrow" } ],
                    "conditions": [
                      { "type": "variable_if", "name": "test_layer", "value": 2 }
                    ]
                  }
                ]
              }
            ]
          }
        }
      ]
    }
    """
}
