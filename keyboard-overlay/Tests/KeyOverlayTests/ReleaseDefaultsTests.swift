import XCTest
@testable import KeyOverlayCore

@MainActor
final class ReleaseDefaultsTests: XCTestCase {
    private func makeModel(
        defaults: UserDefaults,
        monitor: NoopKeyboardMonitor = NoopKeyboardMonitor(),
        scheduler: ManualFadeScheduler = ManualFadeScheduler(),
        transport: MockRawHIDTransport = MockRawHIDTransport(),
        counter: MockCornixKeyboardReportCounter = MockCornixKeyboardReportCounter(),
        karabinerFileURL: URL? = nil,
        karabinerConfigLoader: ((URL) throws -> KarabinerConfig)? = nil
    ) -> AppModel {
        AppModel(
            defaults: defaults,
            permission: StaticInputMonitoringPermission(status: .granted),
            keyboardMonitor: monitor,
            rawHIDTransport: transport,
            fadeScheduler: scheduler,
            karabinerFileURL: karabinerFileURL,
            karabinerConfigLoader: karabinerConfigLoader,
            previewMode: false,
            sourceProbeDelay: 0.01,
            cornixReportCounter: counter
        )
    }

    private func keyEvent(
        usage: UInt32,
        isDown: Bool,
        device: HIDDeviceInfo = HIDDeviceInfo(
            vendorID: 0x3434,
            productID: 0x0123,
            productName: "Generic USB Keyboard",
            transport: "USB"
        )
    ) -> KeyboardHIDEvent {
        KeyboardHIDEvent(
            device: device,
            usagePage: 0x07,
            usage: usage,
            value: isDown ? 1 : 0,
            isDown: isDown
        )
    }

    // MARK: - General-user defaults

    func testDefaultsUseStandardJISAndNoOptionalIntegrations() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.layoutSelection, .standardJIS)
        XCTAssertFalse(store.vialRawHIDEnabled)
        XCTAssertFalse(store.karabinerIntegrationEnabled)
        XCTAssertTrue(store.fallbackFnLayerEnabled)
        XCTAssertEqual(store.fadeOutDelay, 1.4, accuracy: 0.0001)
        XCTAssertNil(store.customLayoutPath)

        let monitor = NoopKeyboardMonitor()
        let transport = MockRawHIDTransport()
        let counter = MockCornixKeyboardReportCounter()
        let model = makeModel(defaults: defaults, monitor: monitor, transport: transport, counter: counter)
        defer { model.stop() }

        XCTAssertEqual(model.layoutSelection, .standardJIS)
        XCTAssertEqual(model.activeLayoutID, .standardJIS)
        XCTAssertFalse(model.vialRawHIDEnabled)
        XCTAssertFalse(model.cornixHIDMonitoringEnabled)
        XCTAssertFalse(model.karabinerIntegrationEnabled)
        XCTAssertEqual(model.currentPreset.keys.count, 81)
        XCTAssertTrue(model.rawHIDStatusText.contains("OFF"))
        XCTAssertTrue(model.karabinerStatusText.contains("OFF"))
        XCTAssertTrue(model.cornixReportDiagnosticsText.contains("OFF"))

        model.start()
        XCTAssertEqual(monitor.startCount, 1)

        // Generic external keyboards react in the default layout, and Shift
        // switches JIS legends without Vial or Karabiner.
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: true))
        XCTAssertEqual(model.keyPresentation(for: "a")?.mainLabel, "A")
        XCTAssertEqual(model.keyPresentation(for: "a")?.isPressed, true)
        XCTAssertEqual(model.activeLayoutID, .standardJIS)
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: false))

        monitor.onEvent?(keyEvent(usage: 0xE1, isDown: true)) // Shift
        XCTAssertEqual(model.keyPresentation(for: "2")?.mainLabel, "\"")
        monitor.onEvent?(keyEvent(usage: 0x1F, isDown: true)) // 2
        XCTAssertEqual(model.keyPresentation(for: "2")?.isPressed, true)
        monitor.onEvent?(keyEvent(usage: 0x1F, isDown: false))
        monitor.onEvent?(keyEvent(usage: 0xE1, isDown: false))
        XCTAssertEqual(model.keyPresentation(for: "2")?.mainLabel, "2")

        // Vial Raw HID must never be opened, stopped, or sampled while OFF.
        XCTAssertEqual(transport.startCount, 0)
        XCTAssertEqual(transport.stopCount, 0)
        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertFalse(transport.isMonitoring)
        XCTAssertFalse(model.rawHIDService.isMonitoring)
        XCTAssertEqual(counter.sampleCount, 0)
        XCTAssertEqual(counter.invalidateCount, 0)

        // Karabiner config is not loaded and no watcher is started.
        XCTAssertFalse(model.isKarabinerWatcherActive)
        XCTAssertEqual(model.karabinerRuleCount, 0)
        XCTAssertNil(model.karabinerProfileName)
    }

    func testVialOptionOffNeverOpensRawHIDEvenWithCornixLayoutAndMenuActions() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let transport = MockRawHIDTransport()
        let counter = MockCornixKeyboardReportCounter(
            sample: CornixReportCounterSample(serviceID: 1, reportCount: 42)
        )
        let model = makeModel(defaults: defaults, monitor: monitor, transport: transport, counter: counter)
        defer { model.stop() }

        model.layoutSelection = .cornixLP42
        model.start()
        monitor.onEvent?(keyEvent(
            usage: 0x04,
            isDown: true,
            device: HIDDeviceInfo(
                vendorID: 0x05AC,
                productID: 0x024F,
                productName: "Karabiner DriverKit VirtualHIDKeyboard 1.8.0",
                manufacturer: "pqrs.org"
            )
        ))
        monitor.onEvent?(keyEvent(
            usage: 0x04,
            isDown: false,
            device: HIDDeviceInfo(
                vendorID: 0x05AC,
                productID: 0x024F,
                productName: "Karabiner DriverKit VirtualHIDKeyboard 1.8.0",
                manufacturer: "pqrs.org"
            )
        ))
        model.retryRawHIDConnection()
        model.restartInputMonitoring()

        XCTAssertFalse(model.vialRawHIDEnabled)
        XCTAssertEqual(transport.startCount, 0)
        XCTAssertEqual(transport.stopCount, 0)
        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertFalse(transport.isMonitoring)
        XCTAssertFalse(model.rawHIDConnected)
        XCTAssertEqual(counter.sampleCount, 0)
        XCTAssertEqual(counter.invalidateCount, 0)
        XCTAssertTrue(model.cornixReportDiagnosticsText.contains("OFF"))
        XCTAssertTrue(model.keyboardSourceStatusText.contains("Vial Raw HID 連携 OFF"))
        // Cornix fallback layers remain usable manually as an option.
        XCTAssertEqual(model.layerStatus.source, .manual)
        XCTAssertEqual(model.layerCount, 10)

        model.stop()
        XCTAssertEqual(transport.stopCount, 0, "stopping while OFF must not touch the Raw HID transport")
    }

    func testVialOptionOnRestoresRawHIDMonitoringAndOffClosesIt() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let transport = MockRawHIDTransport()
        let model = makeModel(defaults: defaults, monitor: monitor, transport: transport)
        defer { model.stop() }

        model.layoutSelection = .cornixLP42
        model.start()
        XCTAssertEqual(transport.startCount, 0)
        XCTAssertFalse(transport.isMonitoring)

        // Turning the option ON after launch opens the dedicated Raw HID manager.
        model.vialRawHIDEnabled = true
        XCTAssertTrue(model.vialRawHIDEnabled)
        XCTAssertEqual(transport.startCount, 1)
        XCTAssertTrue(transport.isMonitoring)
        XCTAssertTrue(model.rawHIDService.isMonitoring)

        // Existing Vial pipeline still works: unlock status, keymap fetch and matrix.
        let layers = 2
        let rows = 8
        let cols = 7
        var values = [UInt16](repeating: 0, count: layers * rows * cols)
        values[(0 * rows * cols) + 0] = 0x002B // KC_TAB
        values[(0 * rows * cols) + 1] = 0x0014 // KC_Q
        values[(1 * rows * cols) + 1] = 0x001E // KC_1
        var keymapBuffer: [UInt8] = []
        for value in values {
            keymapBuffer.append(UInt8((value >> 8) & 0xFF))
            keymapBuffer.append(UInt8(value & 0xFF))
        }
        transport.handler = { request in
            switch request[0] {
            case 0xFE where request[1] == 0x05:
                return .success([0x01, 0x00, 0x01, 0x01, 0x01, 0x02] + [UInt8](repeating: 0xFF, count: 26))
            case 0x11:
                return .success([0x11, UInt8(layers)] + [UInt8](repeating: 0, count: 30))
            case 0x12:
                let offset = Int(request[1]) << 8 | Int(request[2])
                let requested = Int(request[3])
                let end = min(offset + requested, keymapBuffer.count)
                let chunk = offset < keymapBuffer.count ? Array(keymapBuffer[offset..<end]) : []
                var response: [UInt8] = [0x12, request[1], request[2], UInt8(chunk.count)] + chunk
                if response.count < 32 {
                    response.append(contentsOf: [UInt8](repeating: 0, count: 32 - response.count))
                }
                return .success(Array(response.prefix(32)))
            case 0x02 where request[1] == 0x03:
                return .success([0x02, 0x03] + [UInt8](repeating: 0, count: 8))
            default:
                return .failure(.malformedResponse)
            }
        }
        transport.simulateConnect(.cornixLP)
        let fetched = await waitUntil(timeout: 2.0) {
            model.rawHIDConnected
                && model.layerCount == 2
                && model.vialSourceText == "Raw HID（Vial 実機から取得）"
                && model.keyPresentation(for: "L01")?.mainLabel == "Q"
        }
        XCTAssertTrue(fetched)
        XCTAssertTrue(model.rawHIDDiagnosticsText.contains("Vial 解除済み"))

        // Turning it OFF closes the transport immediately and returns to standard mode.
        model.vialRawHIDEnabled = false
        XCTAssertEqual(transport.stopCount, 1)
        XCTAssertFalse(transport.isMonitoring)
        XCTAssertFalse(model.rawHIDService.isMonitoring)
        XCTAssertFalse(model.rawHIDConnected)
        XCTAssertTrue(model.rawHIDStatusText.contains("OFF"))
        XCTAssertTrue(model.cornixReportDiagnosticsText.contains("OFF"))
    }

    func testKarabinerOptionOffDoesNotReadOrWatchAndOnResolvesExistingConfig() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyOverlayKarabinerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let configURL = directory.appendingPathComponent("karabiner.json")
        let fixture = """
        {
          "profiles": [
            {
              "name": "Test Profile",
              "selected": true,
              "simple_modifications": [
                { "from": { "key_code": "a" }, "to": [ { "key_code": "b" } ] }
              ],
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
        try Data(fixture.utf8).write(to: configURL)

        var loaderCalls = 0
        let loader: (URL) throws -> KarabinerConfig = { url in
            loaderCalls += 1
            let data = try Data(contentsOf: url)
            return try KarabinerParser.parse(data: data)
        }

        let monitor = NoopKeyboardMonitor()
        let model = makeModel(
            defaults: defaults,
            monitor: monitor,
            karabinerFileURL: configURL,
            karabinerConfigLoader: loader
        )
        defer { model.stop() }
        model.layoutSelection = .magicKeyboardJIS
        model.start()

        XCTAssertFalse(model.karabinerIntegrationEnabled)
        XCTAssertEqual(loaderCalls, 0, "OFF must not read karabiner.json")
        XCTAssertFalse(model.isKarabinerWatcherActive)
        XCTAssertTrue(model.karabinerStatusText.contains("OFF"))
        XCTAssertNil(model.karabinerProfileName)
        XCTAssertEqual(model.keyPresentation(for: "a")?.mainLabel, "A")

        // Pressing/releasing while OFF must not feed the Karabiner resolver.
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: true))
        XCTAssertEqual(model.keyPresentation(for: "a")?.mainLabel, "A")
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: false))
        XCTAssertEqual(loaderCalls, 0)

        // Turning the option ON loads the config and starts the watcher.
        model.karabinerIntegrationEnabled = true
        XCTAssertGreaterThanOrEqual(loaderCalls, 1)
        XCTAssertTrue(model.isKarabinerWatcherActive)
        XCTAssertEqual(model.karabinerProfileName, "Test Profile")
        XCTAssertGreaterThan(model.karabinerRuleCount, 0)
        XCTAssertEqual(model.keyPresentation(for: "a")?.mainLabel, "B")

        // Existing complex_modifications + set_variable layer behavior works.
        XCTAssertEqual(model.keyPresentation(for: "space")?.sublabel, "L2")
        monitor.onEvent?(keyEvent(usage: 0x2C, isDown: true)) // spacebar
        XCTAssertEqual(model.layerStatus.index, 2)
        XCTAssertEqual(model.layerStatus.source, .karabiner)
        XCTAssertEqual(model.keyPresentation(for: "h")?.mainLabel, "←")
        monitor.onEvent?(keyEvent(usage: 0x2C, isDown: false))
        XCTAssertEqual(model.layerStatus.index, 0)
        XCTAssertEqual(model.keyPresentation(for: "h")?.mainLabel, "H")

        // Turning OFF stops watching and falls back to standard labels.
        let callsBeforeOff = loaderCalls
        model.karabinerIntegrationEnabled = false
        XCTAssertFalse(model.isKarabinerWatcherActive)
        XCTAssertEqual(loaderCalls, callsBeforeOff, "OFF must not read the file again")
        XCTAssertTrue(model.karabinerStatusText.contains("OFF"))
        XCTAssertEqual(model.keyPresentation(for: "a")?.mainLabel, "A")
        XCTAssertEqual(model.keyPresentation(for: "space")?.sublabel, nil)
    }

    func testStandardUSLayoutShowsUSLegendsAndShift() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let model = makeModel(defaults: defaults, monitor: monitor)
        defer { model.stop() }
        model.layoutSelection = .standardUS
        model.start()

        XCTAssertEqual(model.activeLayoutID, .standardUS)
        XCTAssertEqual(model.currentPreset.keys.count, 76)
        monitor.onEvent?(keyEvent(usage: 0x1F, isDown: true)) // 2
        XCTAssertEqual(model.keyPresentation(for: "2")?.mainLabel, "2")
        XCTAssertEqual(model.keyPresentation(for: "minus")?.mainLabel, "-")
        monitor.onEvent?(keyEvent(usage: 0x1F, isDown: false))

        monitor.onEvent?(keyEvent(usage: 0xE1, isDown: true)) // Shift
        XCTAssertEqual(model.keyPresentation(for: "2")?.mainLabel, "@")
        XCTAssertEqual(model.keyPresentation(for: "minus")?.mainLabel, "_")
        XCTAssertEqual(model.keyPresentation(for: "equal")?.mainLabel, "+")
        XCTAssertEqual(model.keyPresentation(for: "quote")?.mainLabel, "\"")
        XCTAssertEqual(model.keyPresentation(for: "lbracket")?.mainLabel, "{")
        XCTAssertEqual(model.keyPresentation(for: "backslash")?.mainLabel, "|")
        monitor.onEvent?(keyEvent(usage: 0xE1, isDown: false))
        XCTAssertEqual(model.keyPresentation(for: "2")?.mainLabel, "2")
    }

    // MARK: - Custom JSON

    func testCustomJSONLoadsLayersLabelsHidUsageAndResets() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let model = makeModel(defaults: defaults, monitor: monitor)
        defer { model.stop() }
        model.start()
        XCTAssertEqual(model.activeLayoutID, .standardJIS)

        let exampleURL = try XCTUnwrap(LayoutPresetStore.exampleCustomLayoutURL())
        try model.loadCustomLayout(from: exampleURL)
        XCTAssertEqual(model.layoutSelection, .custom)
        XCTAssertEqual(model.activeLayoutID, .custom)
        XCTAssertEqual(model.customLayoutName, "カスタムマクロパッド (15キー)")
        XCTAssertEqual(model.layerCount, 2)
        XCTAssertEqual(model.keyPresentation(for: "k00")?.mainLabel, "Esc")
        XCTAssertEqual(model.keyPresentation(for: "k01")?.mainLabel, "1")
        XCTAssertEqual(model.keyPresentation(for: "k23")?.mainLabel, "D")
        XCTAssertEqual(model.currentPreset.effectiveLabelStyle, .jis)
        XCTAssertEqual(defaults.string(forKey: SettingsKey.customLayoutPath), exampleURL.path)

        // Layer 1 is activated by holding F13 (hidUsage 0x68) on the MO(1) key.
        monitor.onEvent?(keyEvent(usage: 0x68, isDown: true))
        XCTAssertEqual(model.layerStatus.index, 1)
        XCTAssertEqual(model.layerStatus.source, .binding)
        XCTAssertEqual(model.keyPresentation(for: "k00")?.mainLabel, "Esc")
        XCTAssertEqual(model.keyPresentation(for: "k01")?.mainLabel, "Copy")
        XCTAssertEqual(model.keyPresentation(for: "k04")?.mainLabel, "Find")
        XCTAssertEqual(model.keyPresentation(for: "k21")?.mainLabel, "Select All")
        XCTAssertEqual(model.keyPresentation(for: "k23")?.mainLabel, "←")
        XCTAssertEqual(model.keyPresentation(for: "k24")?.mainLabel, "→")
        XCTAssertEqual(model.keyPresentation(for: "k20")?.isPressed, true)
        XCTAssertEqual(model.keyPresentation(for: "k20")?.isLayerActiveSource, true)
        XCTAssertEqual(model.keyPresentation(for: "k20")?.sublabel, "L1")

        monitor.onEvent?(keyEvent(usage: 0x68, isDown: false))
        XCTAssertEqual(model.layerStatus.index, 0)
        XCTAssertEqual(model.keyPresentation(for: "k01")?.mainLabel, "1")
        XCTAssertEqual(model.keyPresentation(for: "k21")?.mainLabel, "A")

        // Manual layer selection also works for custom layered layouts.
        model.selectManualLayer(1)
        XCTAssertEqual(model.layerStatus.index, 1)
        XCTAssertEqual(model.keyPresentation(for: "k02")?.mainLabel, "Paste")

        // Invalid JSON must not replace the active layout.
        let invalid = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyOverlayInvalid-\(UUID().uuidString).json")
        try Data("{ not json".utf8).write(to: invalid)
        defer { try? FileManager.default.removeItem(at: invalid) }
        XCTAssertThrowsError(try model.loadCustomLayout(from: invalid))
        XCTAssertEqual(model.activeLayoutID, .custom)
        XCTAssertEqual(model.customLayoutName, "カスタムマクロパッド (15キー)")
        model.reportCustomLayoutLoadFailure(NSError(domain: "KeyOverlayTests", code: 1))
        XCTAssertNotNil(model.lastErrorMessage)

        model.resetCustomLayout()
        XCTAssertEqual(model.layoutSelection, .standardJIS)
        XCTAssertEqual(model.activeLayoutID, .standardJIS)
        XCTAssertNil(model.customLayoutName)
        XCTAssertNil(defaults.string(forKey: SettingsKey.customLayoutPath))
        XCTAssertEqual(model.layerCount, 1)
    }

    func testCustomJSONSupportsUSLabelStyleLiteralLabelsAndPartialLayers() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyOverlayCustomTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("custom.json")
        let json = """
        {
          "schemaVersion": 1,
          "presetId": "custom",
          "name": "My Pad",
          "description": "test",
          "labelStyle": "us",
          "keys": [
            { "id": "a", "x": 0, "y": 0, "w": 1, "h": 1, "defaultCode": "hyphen" },
            { "id": "b", "x": 1, "y": 0, "w": 1, "h": 1, "defaultCode": "KC_2" },
            { "id": "c", "x": 2, "y": 0, "w": 1, "h": 1, "defaultCode": "My Label" }
          ],
          "layers": [
            { "name": "Base", "keys": { "a": "hyphen", "b": "KC_2", "c": "My Label" } },
            { "name": "Alt", "keys": { "a": "_" } }
          ]
        }
        """
        try Data(json.utf8).write(to: url)
        let monitor = NoopKeyboardMonitor()
        let model = makeModel(defaults: defaults, monitor: monitor)
        defer { model.stop() }
        model.start()
        try model.loadCustomLayout(from: url)
        XCTAssertEqual(model.currentPreset.effectiveLabelStyle, .us)
        XCTAssertEqual(model.keyPresentation(for: "a")?.mainLabel, "-")
        XCTAssertEqual(model.keyPresentation(for: "b")?.mainLabel, "2")
        XCTAssertEqual(model.keyPresentation(for: "c")?.mainLabel, "My Label")
        // Missing keys in higher layers fall back to lower layers/defaultCode.
        model.selectManualLayer(1)
        XCTAssertEqual(model.keyPresentation(for: "a")?.mainLabel, "_")
        XCTAssertEqual(model.keyPresentation(for: "b")?.mainLabel, "2")
        XCTAssertEqual(model.keyPresentation(for: "c")?.mainLabel, "My Label")
        monitor.onEvent?(keyEvent(usage: 0xE1, isDown: true))
        XCTAssertEqual(model.keyPresentation(for: "b")?.mainLabel, "@")
        monitor.onEvent?(keyEvent(usage: 0xE1, isDown: false))
    }

    // MARK: - Settings persistence / fallback

    func testSettingsPersistOptionsAndInvalidValuesFallBack() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        var store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.layoutSelection, .standardJIS)
        XCTAssertFalse(store.vialRawHIDEnabled)
        XCTAssertFalse(store.karabinerIntegrationEnabled)

        store.layoutSelection = .standardUS
        store.vialRawHIDEnabled = true
        store.karabinerIntegrationEnabled = true
        store.fadeOutDelay = 2.0
        store.fallbackFnLayerEnabled = false
        store.manualLayerIndex = 3
        store.customLayoutPath = "/tmp/custom.json"

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.layoutSelection, .standardUS)
        XCTAssertTrue(reloaded.vialRawHIDEnabled)
        XCTAssertTrue(reloaded.karabinerIntegrationEnabled)
        XCTAssertEqual(reloaded.fadeOutDelay, 2.0, accuracy: 0.0001)
        XCTAssertFalse(reloaded.fallbackFnLayerEnabled)
        XCTAssertEqual(reloaded.manualLayerIndex, 3)
        XCTAssertEqual(reloaded.customLayoutPath, "/tmp/custom.json")
        XCTAssertTrue(defaults.bool(forKey: SettingsKey.vialRawHIDEnabled))

        // Invalid persisted values must not crash and fall back sensibly.
        defaults.set("not-a-layout", forKey: SettingsKey.layoutSelection)
        defaults.set(-2, forKey: SettingsKey.manualLayerIndex)
        defaults.set(-5.0, forKey: SettingsKey.fadeOutDelay)
        let invalid = SettingsStore(defaults: defaults)
        XCTAssertEqual(invalid.layoutSelection, .standardJIS)
        XCTAssertEqual(invalid.manualLayerIndex, 0)
        XCTAssertEqual(invalid.fadeOutDelay, FadeDelayOption.standard.rawValue, accuracy: 0.0001)

        // AppModel takes option changes from UserDefaults on launch.
        defaults.set(true, forKey: SettingsKey.vialRawHIDEnabled)
        defaults.set(true, forKey: SettingsKey.karabinerIntegrationEnabled)
        defaults.set(LayoutSelection.standardUS.rawValue, forKey: SettingsKey.layoutSelection)
        let transport = MockRawHIDTransport()
        let model = makeModel(defaults: defaults, transport: transport)
        defer { model.stop() }
        XCTAssertTrue(model.vialRawHIDEnabled)
        XCTAssertTrue(model.karabinerIntegrationEnabled)
        // Vial ON with a persisted generic standard layout normalizes to
        // automatic detection so Cornix LP is recognized on launch.
        XCTAssertEqual(model.layoutSelection, .automatic)
        XCTAssertEqual(model.activeLayoutID, .standardJIS)
        XCTAssertEqual(SettingsStore(defaults: defaults).layoutSelection, .automatic)
        model.start()
        XCTAssertEqual(transport.startCount, 1)
    }

    func testPersistedInvalidCustomLayoutFallsBackToStandardJIS() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyOverlayMissing-\(UUID().uuidString).json")
        defaults.set(LayoutSelection.custom.rawValue, forKey: SettingsKey.layoutSelection)
        defaults.set(missingURL.path, forKey: SettingsKey.customLayoutPath)

        let monitor = NoopKeyboardMonitor()
        let transport = MockRawHIDTransport()
        let model = makeModel(defaults: defaults, monitor: monitor, transport: transport)
        defer { model.stop() }
        XCTAssertEqual(model.layoutSelection, .standardJIS)
        XCTAssertEqual(model.activeLayoutID, .standardJIS)
        XCTAssertNil(model.customLayoutName)
        XCTAssertNil(defaults.string(forKey: SettingsKey.customLayoutPath))
        XCTAssertNotNil(model.lastErrorMessage)
        model.start()
        XCTAssertEqual(model.currentPreset.keys.count, 81)
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: true))
        XCTAssertEqual(model.keyPresentation(for: "a")?.mainLabel, "A")
        monitor.onEvent?(keyEvent(usage: 0x04, isDown: false))
    }

    func testModelPersistenceRoundTripForTogglesAndLayout() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = makeModel(defaults: defaults)
        defer { model.stop() }
        model.vialRawHIDEnabled = true
        XCTAssertEqual(model.layoutSelection, .automatic)
        model.karabinerIntegrationEnabled = true
        // An explicit standard selection after Vial ON is allowed and surfaces
        // the automatic-layout recommendation in the UI.
        model.layoutSelection = .standardUS
        model.fallbackFnLayerEnabled = false
        model.setFadeOutDelay(3.0)
        model.positionAdjustmentEnabled = true
        model.positionAdjustmentEnabled = false
        model.selectManualLayer(0)

        XCTAssertTrue(model.recommendsAutomaticLayoutForVial)
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.layoutSelection, .standardUS)
        XCTAssertTrue(store.vialRawHIDEnabled)
        XCTAssertTrue(store.karabinerIntegrationEnabled)
        XCTAssertFalse(store.fallbackFnLayerEnabled)
        XCTAssertEqual(store.fadeOutDelay, 3.0, accuracy: 0.0001)
    }

    // MARK: - Vial ON automatic layout migration

    private static let virtualKeyboard = HIDDeviceInfo(
        vendorID: 0x05AC,
        productID: 0x024F,
        productName: "Karabiner DriverKit VirtualHIDKeyboard 1.8.0",
        manufacturer: "pqrs.org"
    )

    private func keyEvent(
        usage: UInt32,
        isDown: Bool,
        device: HIDDeviceInfo,
        timestamp: TimeInterval = Date().timeIntervalSince1970
    ) -> KeyboardHIDEvent {
        KeyboardHIDEvent(
            device: device,
            usagePage: 0x07,
            usage: usage,
            value: isDown ? 1 : 0,
            isDown: isDown,
            timestamp: timestamp
        )
    }

    func testTurningVialOnFromDefaultStandardSwitchesToAutomaticAndPersists() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = NoopKeyboardMonitor()
        let transport = MockRawHIDTransport()
        let model = makeModel(defaults: defaults, monitor: monitor, transport: transport)
        defer { model.stop() }

        XCTAssertEqual(model.layoutSelection, .standardJIS)
        XCTAssertFalse(model.recommendsAutomaticLayoutForVial)
        model.start()

        // Turning Vial ON from the default standard JIS layout must enable
        // automatic detection automatically.
        model.vialRawHIDEnabled = true
        XCTAssertEqual(model.layoutSelection, .automatic)
        XCTAssertFalse(model.recommendsAutomaticLayoutForVial)
        XCTAssertEqual(SettingsStore(defaults: defaults).layoutSelection, .automatic)
        XCTAssertEqual(transport.startCount, 1)

        // Same behavior when the generic US layout was selected while Vial was OFF.
        model.vialRawHIDEnabled = false
        model.layoutSelection = .standardUS
        XCTAssertEqual(model.layoutSelection, .standardUS)
        model.vialRawHIDEnabled = true
        XCTAssertEqual(model.layoutSelection, .automatic)
        XCTAssertEqual(SettingsStore(defaults: defaults).layoutSelection, .automatic)

        // A manual standard choice while Vial is ON is preserved, but the model
        // recommends automatic layout so the UI can guide the user.
        model.layoutSelection = .standardJIS
        XCTAssertEqual(model.layoutSelection, .standardJIS)
        XCTAssertTrue(model.recommendsAutomaticLayoutForVial)
        model.layoutSelection = .standardUS
        XCTAssertTrue(model.recommendsAutomaticLayoutForVial)
        model.layoutSelection = .automatic
        XCTAssertFalse(model.recommendsAutomaticLayoutForVial)

        // Manual non-standard layouts (Cornix / Magic / custom) are not changed.
        model.layoutSelection = .cornixLP42
        model.vialRawHIDEnabled = false
        model.vialRawHIDEnabled = true
        XCTAssertEqual(model.layoutSelection, .cornixLP42)
        XCTAssertFalse(model.recommendsAutomaticLayoutForVial)
    }

    func testPersistedVialOnWithoutLayoutStartsAutomaticAndDetectsCornix48Keys() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        // Simulate the owner report: Vial is ON, layoutSelection was never saved.
        defaults.set(true, forKey: SettingsKey.vialRawHIDEnabled)
        defaults.removeObject(forKey: SettingsKey.layoutSelection)

        let monitor = NoopKeyboardMonitor()
        let transport = MockRawHIDTransport()
        let counter = MockCornixKeyboardReportCounter(
            sample: CornixReportCounterSample(serviceID: 7, reportCount: 100)
        )
        let model = makeModel(defaults: defaults, monitor: monitor, transport: transport, counter: counter)
        defer { model.stop() }

        XCTAssertTrue(model.vialRawHIDEnabled)
        XCTAssertEqual(model.layoutSelection, .automatic)
        XCTAssertEqual(model.activeLayoutID, .standardJIS)
        XCTAssertEqual(SettingsStore(defaults: defaults).layoutSelection, .automatic)
        XCTAssertFalse(model.recommendsAutomaticLayoutForVial)

        model.start()
        XCTAssertEqual(transport.startCount, 1)
        XCTAssertEqual(monitor.startCount, 1)

        // Cornix LP typing behind Karabiner's virtual keyboard increments the
        // BLE report counter, so automatic detection switches to Cornix LP (48).
        counter.sampleValue = CornixReportCounterSample(serviceID: 7, reportCount: 102)
        monitor.onEvent?(keyEvent(usage: 0x14, isDown: true, device: Self.virtualKeyboard)) // Q
        XCTAssertEqual(model.activeLayoutID, .cornixLP42)
        XCTAssertEqual(model.currentPreset.keys.count, 48)
        XCTAssertEqual(model.layerCount, 10)
        XCTAssertEqual(model.keyPresentation(for: "L01")?.mainLabel, "Q")
        XCTAssertEqual(model.keyPresentation(for: "L01")?.isPressed, true)
        XCTAssertTrue(model.keyboardSourceStatusText.contains("Cornix LP"))
        monitor.onEvent?(keyEvent(usage: 0x14, isDown: false, device: Self.virtualKeyboard))
    }

    func testVialAndKarabinerOnAutoDetectsCornixAndShows48KeysThenMagic() async throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyOverlayAutoKarabiner-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let configURL = directory.appendingPathComponent("karabiner.json")
        try Data("{}".utf8).write(to: configURL)
        var loaderCalls = 0
        let loader: (URL) throws -> KarabinerConfig = { url in
            loaderCalls += 1
            let data = try Data(contentsOf: url)
            return try KarabinerParser.parse(data: data)
        }
        defaults.set(true, forKey: SettingsKey.vialRawHIDEnabled)
        defaults.set(true, forKey: SettingsKey.karabinerIntegrationEnabled)
        defaults.removeObject(forKey: SettingsKey.layoutSelection)

        let monitor = NoopKeyboardMonitor()
        let transport = MockRawHIDTransport()
        let counter = MockCornixKeyboardReportCounter(
            sample: CornixReportCounterSample(serviceID: 9, reportCount: 200)
        )
        let model = makeModel(
            defaults: defaults,
            monitor: monitor,
            transport: transport,
            counter: counter,
            karabinerFileURL: configURL,
            karabinerConfigLoader: loader
        )
        defer { model.stop() }

        XCTAssertEqual(model.layoutSelection, .automatic)
        XCTAssertTrue(model.vialRawHIDEnabled)
        XCTAssertTrue(model.karabinerIntegrationEnabled)
        model.start()
        XCTAssertTrue(model.isKarabinerWatcherActive)
        XCTAssertGreaterThanOrEqual(loaderCalls, 1)
        XCTAssertEqual(transport.startCount, 1)

        // Cornix LP behind the Karabiner virtual keyboard -> Cornix LP (48 keys).
        counter.sampleValue = CornixReportCounterSample(serviceID: 9, reportCount: 203)
        monitor.onEvent?(keyEvent(usage: 0x14, isDown: true, device: Self.virtualKeyboard)) // Q
        XCTAssertEqual(model.activeLayoutID, .cornixLP42)
        XCTAssertEqual(model.currentPreset.keys.count, 48)
        XCTAssertEqual(model.layerCount, 10)
        XCTAssertEqual(model.keyPresentation(for: "L01")?.mainLabel, "Q")
        XCTAssertEqual(model.keyPresentation(for: "L01")?.isPressed, true)
        XCTAssertTrue(model.keyboardSourceStatusText.contains("Cornix LP"))
        monitor.onEvent?(keyEvent(usage: 0x14, isDown: false, device: Self.virtualKeyboard))

        // After the attribution window, an unchanged BLE counter means another
        // keyboard (Magic Keyboard) -> automatic layout switches back.
        try? await Task.sleep(nanoseconds: 40_000_000)
        monitor.onEvent?(keyEvent(usage: 0x16, isDown: true, device: Self.virtualKeyboard)) // S
        XCTAssertEqual(model.activeLayoutID, .magicKeyboardJIS)
        XCTAssertEqual(model.currentPreset.keys.count, 81)
        XCTAssertEqual(model.keyPresentation(for: "s")?.mainLabel, "S")
        XCTAssertEqual(model.keyPresentation(for: "s")?.isPressed, true)
        XCTAssertTrue(model.keyboardSourceStatusText.contains("Magic Keyboard"))
        monitor.onEvent?(keyEvent(usage: 0x16, isDown: false, device: Self.virtualKeyboard))
    }
}
