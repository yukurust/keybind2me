import Combine
import Foundation

/// Central coordinator for KeyOverlay. It is @MainActor-isolated and takes all HID,
/// permission, persistence, and timer dependencies via injection so logic can be
/// unit-tested without physical keyboards or TCC permission.
@MainActor
public final class AppModel: ObservableObject {
    // MARK: - Dependencies

    public let defaults: UserDefaults
    public let permission: InputMonitoringPermissionProviding
    public let keyboardMonitor: KeyboardInputMonitoring
    public let rawHIDService: VialRawHIDService
    public let positionStore: PanelPositionStore
    public let fadeController: OverlayFadeController
    public let karabinerFileURL: URL?
    public let isPreviewMode: Bool
    public weak var panelController: PanelController?

    private let settings: SettingsStore

    // MARK: - Published UI state

    @Published public var layoutSelection: LayoutSelection {
        didSet {
            guard oldValue != layoutSelection else { return }
            settings.layoutSelection = layoutSelection
            applyLayoutSelectionChange()
        }
    }

    @Published public private(set) var activeLayoutID: LayoutPresetID
    @Published public private(set) var presentations: [KeyPresentation] = []
    @Published public private(set) var layerStatus: LayerStatus = LayerStatus(index: 0, name: "Base", source: .base)
    @Published public private(set) var isOverlayShown: Bool = false
    @Published public private(set) var inputMonitoringStatus: InputMonitoringAuthorization = .unknown
    @Published public private(set) var fadeOutDelay: TimeInterval
    @Published public private(set) var manualLayerIndex: Int
    @Published public private(set) var layerCount: Int = 1
    @Published public private(set) var karabinerStatusText: String = "Karabiner: 未読み込み"
    @Published public private(set) var karabinerRuleCount: Int = 0
    @Published public private(set) var karabinerProfileName: String?
    @Published public private(set) var vialSourceText: String = "内蔵プリセット"
    @Published public private(set) var rawHIDStatusText: String = "Raw HID 未監視"
    @Published public private(set) var rawHIDDiagnosticsText: String = "Vial 診断: 未接続"
    @Published public private(set) var rawHIDConnected: Bool = false
    @Published public private(set) var hidMonitorStatusText: String = "入力監視 未開始"
    @Published public private(set) var activeDeviceName: String?
    @Published public private(set) var lastErrorMessage: String?
    @Published public private(set) var hotKeyStatusText: String = "グローバルショートカット 未登録"
    /// In-memory diagnostics for distinguishing Cornix LP from Magic Keyboard
    /// behind Karabiner's virtual keyboard (and Headmouse's Raw HID seize).
    @Published public private(set) var keyboardSourceStatusText: String = "入力元判定: 未判定"
    @Published public private(set) var cornixReportDiagnosticsText: String = "Cornix BLE レポート: 未検出"
    @Published public private(set) var lastKeyboardInputDiagnosticsText: String = "最終入力: なし"

    @Published public var cornixHIDMonitoringEnabled: Bool {
        didSet {
            guard oldValue != cornixHIDMonitoringEnabled else { return }
            settings.cornixHIDMonitoringEnabled = cornixHIDMonitoringEnabled
            applyCornixMonitoringChange()
        }
    }

    @Published public var fallbackFnLayerEnabled: Bool {
        didSet {
            guard oldValue != fallbackFnLayerEnabled else { return }
            settings.fallbackFnLayerEnabled = fallbackFnLayerEnabled
            cornixLayerState.fallbackFnLayerEnabled = fallbackFnLayerEnabled
            refreshPresentation()
        }
    }

    @Published public var positionAdjustmentEnabled: Bool = false {
        didSet {
            guard oldValue != positionAdjustmentEnabled else { return }
            fadeController.setManuallyForced(positionAdjustmentEnabled)
            panelController?.setPositionAdjustmentEnabled(positionAdjustmentEnabled)
            if !positionAdjustmentEnabled {
                // Persist the final dragged coordinates exactly when locking.
                panelController?.persistCurrentPosition(using: positionStore)
            }
            updateRawHIDPolling()
            refreshPresentation()
        }
    }

    // MARK: - Private state

    private var presets: [LayoutPresetID: KeyLayoutPreset]
    private var vialKeymaps: [LayoutPresetID: VialKeymap] = [:]
    private var cornixDefaultKeymap: VialKeymap
    private var karabinerConfig: KarabinerConfig = .empty
    private var karabinerResolver = KarabinerResolver(config: .empty)
    private var karabinerState = KarabinerState()
    private var cornixLayerState: CornixLayerState
    private var hasStarted = false
    private var karabinerWatcher: KarabinerConfigWatcher?
    private var heldStandardUsages: Set<UInt32> = []
    private var standardUsageCounts: [UInt32: Int] = [:]
    private var standardKarabinerTokens: [UInt32: String] = [:]
    private var cornixKarabinerTokens: [String: String] = [:]
    private var rawFadeTokens: Set<String> = []
    private var activeDeviceInfo: HIDDeviceInfo?
    private var rawHIDDeviceInfo: HIDDeviceInfo?
    private var previewPressedKeyIDs: Set<String> = []
    private var karabinerConfigAppliedExternally = false
    private let sourceProbeDelay: TimeInterval
    private var sourceProbeTask: Task<Void, Never>?
    public let cornixReportCounter: CornixKeyboardReportCounting?
    private var sourceClassifier = CornixKeyboardSourceClassifier()
    private var hasCornixReportCounterSample = false

    // MARK: - Initialization

    public init(
        defaults: UserDefaults = .standard,
        permission: InputMonitoringPermissionProviding? = nil,
        keyboardMonitor: KeyboardInputMonitoring? = nil,
        rawHIDTransport: RawHIDTransporting? = nil,
        fadeScheduler: FadeTimerScheduling? = nil,
        karabinerFileURL: URL? = KarabinerConfigWatcher.defaultConfigURL,
        previewMode: Bool = false,
        sourceProbeDelay: TimeInterval = 0.12,
        cornixReportCounter: CornixKeyboardReportCounting? = nil
    ) {
        let store = SettingsStore(defaults: defaults)
        self.defaults = defaults
        self.settings = store
        self.isPreviewMode = previewMode
        self.karabinerFileURL = karabinerFileURL
        self.sourceProbeDelay = max(0.01, sourceProbeDelay)
        self.cornixReportCounter = cornixReportCounter ?? (previewMode ? nil : IORegistryCornixKeyboardReportCounter())

        let loadedPresets = AppModel.loadBundledPresets()
        self.presets = loadedPresets

        let fallbackKeymap: VialKeymap
        if let cornixPreset = loadedPresets[.cornixLP42],
           let keymap = VialKeymap.fromPreset(cornixPreset) {
            fallbackKeymap = keymap
        } else {
            fallbackKeymap = (try? VialKeymap(
                layers: [[["KC_NO"]]],
                layerNames: ["Base"],
                sourceDescription: "fallback"
            )) ?? VialKeymap.fallback
        }
        self.cornixDefaultKeymap = fallbackKeymap
        self.vialKeymaps[.cornixLP42] = fallbackKeymap

        let selection = store.layoutSelection
        self.layoutSelection = selection
        let initialLayout = selection.presetID ?? .magicKeyboardJIS
        self.activeLayoutID = initialLayout

        let manualIndex = max(0, store.manualLayerIndex)
        self.manualLayerIndex = manualIndex
        self.layerCount = fallbackKeymap.layerCount
        let fadeDelay = store.fadeOutDelay
        self.fadeOutDelay = fadeDelay

        self.permission = permission ?? (previewMode ? StaticInputMonitoringPermission(status: .granted) : SystemInputMonitoringPermission())
        self.keyboardMonitor = keyboardMonitor ?? (previewMode ? NoopKeyboardMonitor() : IOKitKeyboardMonitor())
        let transport: RawHIDTransporting = rawHIDTransport
            ?? (previewMode ? MockRawHIDTransport() : IOKitRawHIDTransport())
        self.rawHIDService = VialRawHIDService(transport: transport, rows: 8, cols: 7)
        self.positionStore = PanelPositionStore(defaults: defaults)
        self.fadeController = OverlayFadeController(
            delay: fadeDelay,
            scheduler: fadeScheduler ?? TaskFadeTimerScheduler()
        )
        self.cornixHIDMonitoringEnabled = store.cornixHIDMonitoringEnabled
        self.fallbackFnLayerEnabled = store.fallbackFnLayerEnabled
        self.cornixLayerState = CornixLayerState(
            monitoringEnabled: store.cornixHIDMonitoringEnabled,
            rawHIDConnected: false,
            heldFallbackLayers: [:],
            fallbackFnLayerEnabled: store.fallbackFnLayerEnabled,
            manualLayerIndex: manualIndex,
            layerCount: fallbackKeymap.layerCount
        )

        refreshCornixSourceBaseline()
        configureAfterInit()
    }

    private static func loadBundledPresets() -> [LayoutPresetID: KeyLayoutPreset] {
        do {
            return try LayoutPresetStore.loadBundled()
        } catch {
            // Never crash on a missing resource; keep the app running with empty layouts
            // and surface the error through lastErrorMessage.
            var fallback: [LayoutPresetID: KeyLayoutPreset] = [:]
            for id in LayoutPresetID.allCases {
                fallback[id] = KeyLayoutPreset(
                    schemaVersion: 1,
                    presetId: id,
                    name: id == .magicKeyboardJIS ? "Magic Keyboard (JIS)" : "Cornix LP (48)",
                    description: "プリセットの読み込みに失敗しました: \(error.localizedDescription)",
                    keys: []
                )
            }
            return fallback
        }
    }

    private func configureAfterInit() {
        // Fade callbacks
        fadeController.onChange = { [weak self] _ in
            guard let self else { return }
            if self.fadeController.isOverlayVisible,
               self.cornixHIDMonitoringEnabled,
               !self.rawHIDConnected {
                // Overlay display is a good moment to retry a previously
                // exclusive Raw HID open (for example after Headmouse exits).
                self.rawHIDService.retryConnectionNow()
            }
            self.updateRawHIDPolling()
            self.refreshPresentation()
        }

        // Standard keyboard HID callbacks
        keyboardMonitor.onEvent = { [weak self] event in
            self?.handleKeyboardEvent(event)
        }
        keyboardMonitor.onDeviceConnected = { [weak self] device in
            self?.handleDeviceConnected(device)
        }
        keyboardMonitor.onStatusChange = { [weak self] text in
            guard let self, self.hidMonitorStatusText != text else { return }
            self.hidMonitorStatusText = text
        }

        // Raw HID/Vial callbacks
        rawHIDService.onConnectionChange = { [weak self] connected, info in
            self?.handleRawConnectionChange(connected: connected, info: info)
        }
        rawHIDService.onStatusChange = { [weak self] text in
            self?.rawHIDStatusText = text
        }
        rawHIDService.onMatrixUpdate = { [weak self] positions in
            self?.handleRawMatrixUpdate(positions)
        }
        rawHIDService.onKeymapFetched = { [weak self] keymap in
            self?.applyFetchedVialKeymap(keymap)
        }
        rawHIDService.onDiagnosticsChange = { [weak self] text in
            self?.rawHIDDiagnosticsText = text
        }

        refreshPermissions()

        if let path = settings.vialKeymapPath {
            loadPersistedVialKeymap(path: path)
        }

        // Keep layer counts in sync even before start().
        let keymap = currentCornixKeymap()
        layerCount = keymap.layerCount
        cornixLayerState.setLayerCount(keymap.layerCount)
        let clamped = max(0, min(manualLayerIndex, max(0, keymap.layerCount - 1)))
        manualLayerIndex = clamped
        settings.manualLayerIndex = clamped
        cornixLayerState.selectManualLayer(clamped)

        rawHIDStatusText = cornixHIDMonitoringEnabled ? "Raw HID 待機中" : "Raw HID 監視OFF（手動レイヤーモード）"
        rawHIDDiagnosticsText = rawHIDService.diagnosticsText
        refreshPresentation()
    }

    // MARK: - Lifecycle

    public func start() {
        refreshPermissions()
        if !hasStarted {
            hasStarted = true
            refreshCornixSourceBaseline()
            if let karabinerFileURL {
                reloadKarabinerConfig()
                startKarabinerWatcher(url: karabinerFileURL)
            }
            if !isPreviewMode {
                keyboardMonitor.start()
                if cornixHIDMonitoringEnabled {
                    cornixLayerState.setMonitoringEnabled(true)
                    rawHIDService.setMonitoringEnabled(true)
                } else {
                    cornixLayerState.setMonitoringEnabled(false)
                    rawHIDStatusText = "Raw HID 監視OFF（手動レイヤーモード）"
                }
            }
        }
        updateRawHIDPolling()
        refreshPresentation()
    }

    public func stop() {
        cancelSourceProbe()
        karabinerWatcher?.stop()
        karabinerWatcher = nil
        rawHIDService.setMonitoringEnabled(false)
        keyboardMonitor.stop()
        fadeController.reset()
        if positionAdjustmentEnabled {
            panelController?.persistCurrentPosition(using: positionStore)
        }
        updateRawHIDPolling()
    }

    public func attachPanelController(_ controller: PanelController) {
        panelController = controller
        controller.updateLayout(for: currentPreset)
        controller.setPositionAdjustmentEnabled(positionAdjustmentEnabled)
        controller.overlayVisibilityChanged(isOverlayShown)
    }

    public func updateHotKeyStatus(_ text: String) {
        hotKeyStatusText = text
    }

    // MARK: - Computed helpers

    public var currentPreset: KeyLayoutPreset {
        presets[activeLayoutID] ?? KeyLayoutPreset(
            schemaVersion: 1,
            presetId: activeLayoutID,
            name: activeLayoutID.displayName,
            description: "missing preset",
            keys: []
        )
    }

    public var currentGeometry: LayoutGeometry {
        LayoutGeometry(keys: currentPreset.keys)
    }

    public var activeLayoutDisplayName: String {
        currentPreset.name
    }

    public var isPermissionGranted: Bool {
        inputMonitoringStatus == .granted
    }

    public var currentLayerDisplayText: String {
        if layerStatus.index == 0 && layerStatus.source == .base {
            return "Base"
        }
        return "L\(layerStatus.index) \(layerStatus.name)（\(layerStatus.displayText)）"
    }

    public func keyPresentation(for keyID: String) -> KeyPresentation? {
        presentations.first { $0.keyID == keyID }
    }

    private func currentCornixKeymap() -> VialKeymap {
        vialKeymaps[.cornixLP42] ?? cornixDefaultKeymap
    }

    private func currentKarabinerDeviceInfo() -> HIDDeviceInfo {
        if let activeDeviceInfo {
            return activeDeviceInfo
        }
        if activeLayoutID == .cornixLP42 {
            return rawHIDDeviceInfo ?? .cornixLP
        }
        return .builtInMagicKeyboard
    }

    private func currentPhysicalModifiers() -> Set<String> {
        let heldKeyCodes = heldStandardUsages.compactMap { JISKeyTable.keyCode(forHIDUsage: $0) }
        return Set(heldKeyCodes).intersection(JISKeyTable.modifierKeyCodes)
    }

    private func isShiftHeld() -> Bool {
        !currentPhysicalModifiers().isDisjoint(with: JISKeyTable.shiftModifierKeyCodes)
    }

    // MARK: - Permissions

    @discardableResult
    public func refreshPermissions() -> InputMonitoringAuthorization {
        let status = permission.currentStatus()
        inputMonitoringStatus = status
        return status
    }

    public func requestInputMonitoringPermission() {
        let granted = permission.requestAccess()
        refreshPermissions()
        if granted && !isPreviewMode {
            // Reopen IOHIDManagers so they pick up the newly granted access.
            restartInputMonitoring()
        } else {
            refreshPresentation()
        }
    }

    /// Re-checks Input Monitoring and restarts both dedicated IOHIDManagers.
    /// Useful after granting permission, after a seized keyboard is released,
    /// or when diagnosing why no HID events arrive.
    public func restartInputMonitoring() {
        refreshPermissions()
        guard !isPreviewMode else {
            refreshPresentation()
            return
        }
        keyboardMonitor.stop()
        keyboardMonitor.start()
        if cornixHIDMonitoringEnabled {
            rawHIDService.setMonitoringEnabled(false)
            rawHIDService.setMonitoringEnabled(true)
        } else {
            updateRawHIDPolling()
        }
        refreshPresentation()
    }

    public var shouldShowPermissionGuideOnLaunch: Bool {
        guard !isPreviewMode else { return false }
        if ProcessInfo.processInfo.environment["KEYOVERLAY_DISABLE_PERMISSION_ALERT"] == "1" {
            return false
        }
        return inputMonitoringStatus != .granted
    }

    // MARK: - Standard HID input

    internal func handleDeviceConnected(_ device: HIDDeviceInfo) {
        activeDeviceName = device.displayName
        if layoutSelection == .automatic,
           !device.isKarabinerVirtualKeyboard,
           let matched = DeviceLayoutMatcher.match(device),
           matched != activeLayoutID {
            switchActiveLayout(to: matched)
        }
    }

    internal func handleKeyboardEvent(_ event: KeyboardHIDEvent) {
        guard event.usagePage == 0x07 else { return }
        let keyCode = JISKeyTable.keyCode(forHIDUsage: event.usage)
        let fadeToken = "hid-\(event.usage)"
        let sourceResolution = resolvePhysicalSource(for: event)
        let source = sourceResolution.source
        let resolvedDevice = sourceResolution.device
        let isVirtualKeyboard = event.device.isKarabinerVirtualKeyboard

        updateSourceDiagnostics(
            source: source,
            resolvedDevice: resolvedDevice,
            event: event,
            isVirtualKeyboard: isVirtualKeyboard
        )
        activeDeviceInfo = resolvedDevice
        if isVirtualKeyboard {
            switch source {
            case .cornix:
                activeDeviceName = "Cornix LP（Karabiner 仮想キーボード経由 / BLE レポート検出）"
            case .magic:
                activeDeviceName = "Magic Keyboard（Karabiner 仮想キーボード経由）"
            case .unknown:
                activeDeviceName = event.device.displayName
            }
        } else {
            activeDeviceName = event.device.displayName
        }

        if layoutSelection == .automatic,
           let target = automaticLayoutTarget(for: event, source: source),
           target != activeLayoutID {
            switchActiveLayout(to: target, preserveHeldInput: isVirtualKeyboard)
        }

        if event.isDown {
            if inputMonitoringStatus != .granted {
                inputMonitoringStatus = .granted
            }

            let count = (standardUsageCounts[event.usage] ?? 0) + 1
            standardUsageCounts[event.usage] = count
            if count == 1 {
                heldStandardUsages.insert(event.usage)
                fadeController.keyDown(keyID: fadeToken)
            }

            _ = cornixLayerState.handleFallbackHIDEvent(usage: event.usage, isDown: true)

            if let keyCode {
                feedStandardKarabinerPress(usage: event.usage, keyCode: keyCode, device: resolvedDevice)
            }
            refreshPresentation()
            if layoutSelection == .automatic,
               isVirtualKeyboard,
               source == .unknown,
               activeLayoutID == .cornixLP42,
               cornixHIDMonitoringEnabled,
               rawHIDConnected {
                scheduleSourceProbe(device: .builtInMagicKeyboard)
            }
        } else {
            let existing = standardUsageCounts[event.usage] ?? 0
            if existing <= 1 {
                standardUsageCounts.removeValue(forKey: event.usage)
                if heldStandardUsages.remove(event.usage) != nil {
                    fadeController.keyUp(keyID: fadeToken)
                }
            } else {
                standardUsageCounts[event.usage] = existing - 1
            }
            _ = cornixLayerState.handleFallbackHIDEvent(usage: event.usage, isDown: false)
            if standardKarabinerTokens[event.usage] != nil {
                feedStandardKarabinerRelease(usage: event.usage)
            } else if keyCode == nil {
                // Nothing to release in Karabiner.
            }
            refreshPresentation()
        }
    }

    // MARK: - Physical source resolution (BLE report counter / direct device)

    private func resolvePhysicalSource(
        for event: KeyboardHIDEvent
    ) -> (source: StandardKeyboardSource, device: HIDDeviceInfo) {
        guard event.device.isKarabinerVirtualKeyboard else {
            let matched = DeviceLayoutMatcher.match(event.device)
            let source: StandardKeyboardSource
            switch matched {
            case .cornixLP42?: source = .cornix
            case .magicKeyboardJIS?: source = .magic
            default: source = .unknown
            }
            return (source, event.device)
        }

        let sample = cornixReportCounter?.sample()
        let now = ProcessInfo.processInfo.systemUptime
        let source = sourceClassifier.classify(sample: sample, now: now)
        updateCornixReportDiagnostics(sample: sample)
        switch source {
        case .cornix:
            return (.cornix, .cornixLP)
        case .magic:
            return (.magic, .builtInMagicKeyboard)
        case .unknown:
            return (.unknown, event.device)
        }
    }

    private func automaticLayoutTarget(
        for event: KeyboardHIDEvent,
        source: StandardKeyboardSource
    ) -> LayoutPresetID? {
        if event.device.isKarabinerVirtualKeyboard {
            switch source {
            case .cornix:
                return .cornixLP42
            case .magic:
                return .magicKeyboardJIS
            case .unknown:
                // Raw HID source probing handles this case when Raw HID is
                // available. Without Raw HID, fall back to Magic unless Cornix
                // is manually selected later.
                if !rawHIDConnected, activeLayoutID == .cornixLP42 {
                    return .magicKeyboardJIS
                }
                return nil
            }
        }
        return DeviceLayoutMatcher.match(event.device)
    }

    private func refreshCornixSourceBaseline() {
        let sample = cornixReportCounter?.sample()
        sourceClassifier.resetBaseline(sample: sample)
        updateCornixReportDiagnostics(sample: sample)
    }

    private func updateCornixReportDiagnostics(sample: CornixReportCounterSample?) {
        hasCornixReportCounterSample = sample != nil
        guard let sample else {
            cornixReportDiagnosticsText = "Cornix BLE レポート: 未検出（未接続 / BLE 以外 / 読取不可）"
            return
        }
        let deltaText: String
        if let delta = sourceClassifier.lastDelta {
            deltaText = delta > 0 ? "+\(delta)" : "\(delta)"
        } else {
            deltaText = "—"
        }
        cornixReportDiagnosticsText = "Cornix BLE レポート: \(sample.reportCount) 件（service \(String(sample.serviceID, radix: 16)), 差分 \(deltaText)）"
    }

    private func updateSourceDiagnostics(
        source: StandardKeyboardSource,
        resolvedDevice: HIDDeviceInfo,
        event: KeyboardHIDEvent,
        isVirtualKeyboard: Bool
    ) {
        let sourceText: String
        if isVirtualKeyboard {
            switch source {
            case .cornix:
                sourceText = "Cornix LP（BLE レポート数差分）"
            case .magic:
                sourceText = "Magic Keyboard（Cornix レポート差分なし）"
            case .unknown:
                sourceText = "未判定（Cornix レポートカウンタ未検出）"
            }
        } else {
            sourceText = resolvedDevice.displayName
        }
        keyboardSourceStatusText = "入力元判定: \(sourceText)"
        let keyCode = JISKeyTable.keyCode(forHIDUsage: event.usage) ?? "unknown"
        let label = JISKeyTable.label(for: keyCode, shifted: isShiftHeld())
        let direction = event.isDown ? "押下" : "解放"
        lastKeyboardInputDiagnosticsText = "最終入力: \(sourceText) / \(direction) / \(label) (usage 0x\(String(format: "%02X", event.usage)))"
    }

    private func feedStandardKarabinerPress(usage: UInt32, keyCode: String, device: HIDDeviceInfo) {
        guard !isPreviewMode else { return }
        // When Cornix Raw HID is active, the matrix path feeds Karabiner with the
        // Vial-resolved key codes instead of the final HID output.
        if activeLayoutID == .cornixLP42 && cornixHIDMonitoringEnabled && rawHIDConnected {
            return
        }
        let inputCode: String
        if activeLayoutID == .magicKeyboardJIS {
            if let key = currentPreset.keys.first(where: { $0.defaultCode == keyCode }) {
                inputCode = key.defaultCode
            } else {
                inputCode = keyCode
            }
        } else {
            inputCode = keyCode
        }
        standardKarabinerTokens[usage] = inputCode
        karabinerResolver.press(
            keyCode: inputCode,
            device: device,
            physicalModifiers: currentPhysicalModifiers(),
            state: &karabinerState
        )
    }

    private func feedStandardKarabinerRelease(usage: UInt32) {
        guard let token = standardKarabinerTokens.removeValue(forKey: usage) else { return }
        karabinerResolver.release(keyCode: token, state: &karabinerState)
    }

    // MARK: - Raw HID / Vial input

    private func handleRawConnectionChange(connected: Bool, info: HIDDeviceInfo?) {
        rawHIDConnected = connected
        cornixLayerState.setRawHIDConnected(connected)
        rawHIDStatusText = rawHIDService.statusText
        if connected {
            rawHIDDeviceInfo = info
        } else {
            rawHIDDeviceInfo = nil
            releaseRawFadeTokens()
            cornixKarabinerTokens.removeAll()
            cornixLayerState.rawHeldPositions.removeAll()
            cancelSourceProbe()
            if layoutSelection == .automatic,
               activeLayoutID == .cornixLP42,
               !hasCornixReportCounterSample {
                switchActiveLayout(to: .magicKeyboardJIS, preserveHeldInput: true)
            }
        }
        rawHIDDiagnosticsText = rawHIDService.diagnosticsText
        updateRawHIDPolling()
        refreshPresentation()
    }

    internal func handleRawMatrixUpdate(_ positions: Set<MatrixPosition>) {
        guard cornixHIDMonitoringEnabled, rawHIDConnected else {
            return
        }
        if activeLayoutID != .cornixLP42 {
            // In automatic mode the Karabiner virtual keyboard hides whether the
            // physical source was Cornix LP or another keyboard. A non-empty
            // Cornix Raw HID matrix is positive proof the input came from Cornix.
            guard layoutSelection == .automatic, !positions.isEmpty else { return }
            releaseStandardKarabinerState()
            cancelSourceProbe()
            switchActiveLayout(to: .cornixLP42, preserveHeldInput: true)
        } else if !positions.isEmpty {
            cancelSourceProbe()
        }
        let previous = cornixLayerState.rawHeldPositions
        let newlyPressed = positions.subtracting(previous)
        let released = previous.subtracting(positions)

        // Raw matrix keys keep the overlay alive while held and trigger fade-out after
        // the final release, covering layer-only keys that emit no standard HID output.
        for position in newlyPressed {
            let token = rawFadeToken(for: position)
            if rawFadeTokens.insert(token).inserted {
                fadeController.keyDown(keyID: token)
            }
        }
        for position in released {
            let token = rawFadeToken(for: position)
            if rawFadeTokens.remove(token) != nil {
                fadeController.keyUp(keyID: token)
            }
        }

        // Feed Karabiner with Vial-resolved output keys for keys pressed/released.
        if !isPreviewMode {
            let resolver = VialLayerResolver(keymap: currentCornixKeymap())
            let layerIndex = cornixLayerState.effectiveLayer(resolver: resolver).index
            let device = rawHIDDeviceInfo ?? activeDeviceInfo ?? .cornixLP
            for position in newlyPressed {
                guard let key = currentPreset.keys.first(where: { $0.matrix == position }) else { continue }
                let qmk = QMKKeycodeInterpreter.presentation(
                    for: resolver.keycode(for: key, layer: layerIndex),
                    shifted: isShiftHeld()
                )
                guard !qmk.isHoldLayer, let outputCode = qmk.outputKeyCode else { continue }
                karabinerResolver.press(
                    keyCode: outputCode,
                    device: device,
                    physicalModifiers: currentPhysicalModifiers(),
                    state: &karabinerState
                )
                cornixKarabinerTokens[key.id] = outputCode
            }
            for position in released {
                guard let key = currentPreset.keys.first(where: { $0.matrix == position }),
                      let token = cornixKarabinerTokens.removeValue(forKey: key.id) else { continue }
                karabinerResolver.release(keyCode: token, state: &karabinerState)
            }
        }

        cornixLayerState.updateRawMatrix(positions)
        refreshPresentation()
    }

    private func rawFadeToken(for position: MatrixPosition) -> String {
        "raw-\(position.row)-\(position.col)"
    }

    private func releaseRawFadeTokens() {
        for token in rawFadeTokens {
            fadeController.keyUp(keyID: token)
        }
        rawFadeTokens.removeAll()
    }

    private func applyFetchedVialKeymap(_ keymap: VialKeymap) {
        vialKeymaps[.cornixLP42] = keymap
        vialSourceText = "Raw HID（Vial 実機から取得）"
        rawHIDDiagnosticsText = rawHIDService.diagnosticsText
        updateCornixKeymapState()
        refreshPresentation()
    }

    // MARK: - Raw HID monitoring toggle

    private func applyCornixMonitoringChange() {
        cornixLayerState.setMonitoringEnabled(cornixHIDMonitoringEnabled)
        if cornixHIDMonitoringEnabled {
            rawHIDService.setMonitoringEnabled(true)
        } else {
            rawHIDService.setMonitoringEnabled(false)
            releaseRawFadeTokens()
            cornixKarabinerTokens.removeAll()
            rawHIDConnected = false
            rawHIDDeviceInfo = nil
            rawHIDStatusText = "Raw HID 監視OFF（手動レイヤーモード）"
        }
        updateRawHIDPolling()
        refreshPresentation()
    }

    private func updateRawHIDPolling() {
        let needsRawMatrixSourceDetection = activeLayoutID != .cornixLP42 && !hasCornixReportCounterSample
        let shouldPoll = !isPreviewMode
            && cornixHIDMonitoringEnabled
            && rawHIDConnected
            && (activeLayoutID == .cornixLP42 || needsRawMatrixSourceDetection)
            && fadeController.shouldPollRawHID
            && !positionAdjustmentEnabled
        rawHIDService.setPollingActive(shouldPoll)
    }

    /// Menu action: retry opening Raw HID (after exclusive access ends) or
    /// re-check Vial lock/refetch the keymap when already connected.
    public func retryRawHIDConnection() {
        refreshPermissions()
        guard !isPreviewMode else {
            refreshPresentation()
            return
        }
        if !cornixHIDMonitoringEnabled {
            cornixHIDMonitoringEnabled = true
            return
        }
        rawHIDService.retryConnectionNow(force: true)
        rawHIDDiagnosticsText = rawHIDService.diagnosticsText
        updateRawHIDPolling()
        refreshPresentation()
    }

    // MARK: - Layout switching

    private func applyLayoutSelectionChange() {
        if let presetID = layoutSelection.presetID {
            if activeLayoutID != presetID {
                switchActiveLayout(to: presetID)
            }
        } else if let device = activeDeviceInfo, let matched = DeviceLayoutMatcher.match(device) {
            if activeLayoutID != matched {
                switchActiveLayout(to: matched)
            }
        } else {
            refreshPresentation()
        }
    }

    private func switchActiveLayout(to newLayout: LayoutPresetID, preserveHeldInput: Bool = false) {
        guard activeLayoutID != newLayout || presets[newLayout] != nil else { return }
        cancelSourceProbe()
        if !preserveHeldInput {
            clearHeldInputStateForLayoutSwitch()
        }
        activeLayoutID = newLayout
        if let keymap = vialKeymaps[.cornixLP42] {
            layerCount = keymap.layerCount
            cornixLayerState.setLayerCount(keymap.layerCount)
            manualLayerIndex = max(0, min(manualLayerIndex, max(0, keymap.layerCount - 1)))
            cornixLayerState.selectManualLayer(manualLayerIndex)
        }
        panelController?.updateLayout(for: currentPreset)
        updateRawHIDPolling()
        refreshPresentation()
    }

    private func clearHeldInputStateForLayoutSwitch() {
        cancelSourceProbe()
        for usage in heldStandardUsages {
            fadeController.keyUp(keyID: "hid-\(usage)")
        }
        standardUsageCounts.removeAll()
        heldStandardUsages.removeAll()
        standardKarabinerTokens.removeAll()
        releaseRawFadeTokens()
        cornixKarabinerTokens.removeAll()
        karabinerState = KarabinerState()
        cornixLayerState.rawHeldPositions.removeAll()
        cornixLayerState.heldFallbackLayers.removeAll()
    }

    // MARK: - Physical source detection behind Karabiner's virtual keyboard

    /// Releases standard-HID Karabiner manipulators that were fed while the
    /// layout was still Magic, before switching to Cornix's Vial pipeline.
    private func releaseStandardKarabinerState() {
        for usage in Array(standardKarabinerTokens.keys) {
            guard let token = standardKarabinerTokens.removeValue(forKey: usage) else { continue }
            karabinerResolver.release(keyCode: token, state: &karabinerState)
        }
    }

    /// Re-feeds currently held standard keys to Karabiner after switching back
    /// from Cornix to Magic, because standard feeding is skipped while Cornix
    /// Raw HID mode is active.
    private func replayHeldStandardKarabinerPresses(device: HIDDeviceInfo) {
        for usage in heldStandardUsages where standardKarabinerTokens[usage] == nil {
            guard let keyCode = JISKeyTable.keyCode(forHIDUsage: usage) else { continue }
            feedStandardKarabinerPress(usage: usage, keyCode: keyCode, device: device)
        }
    }

    /// If the layout is Cornix LP in automatic mode and a virtual-keyboard event
    /// arrives, give Raw HID one poll interval to prove the key came from Cornix.
    /// If the Cornix matrix stays empty, the key came from another keyboard, so
    /// fall back to Magic Keyboard.
    private func scheduleSourceProbe(device: HIDDeviceInfo) {
        cancelSourceProbe()
        let seconds = max(0.01, sourceProbeDelay)
        sourceProbeTask = Task { @MainActor [weak self] in
            let nanoseconds = UInt64(seconds * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled, let self else { return }
            self.sourceProbeTask = nil
            guard self.layoutSelection == .automatic,
                  self.activeLayoutID == .cornixLP42,
                  self.cornixHIDMonitoringEnabled,
                  self.rawHIDConnected,
                  self.cornixLayerState.rawHeldPositions.isEmpty,
                  self.rawHIDService.lastMatrix.isEmpty else { return }
            self.switchActiveLayout(to: .magicKeyboardJIS, preserveHeldInput: true)
            self.replayHeldStandardKarabinerPresses(device: device)
            self.refreshPresentation()
        }
    }

    private func cancelSourceProbe() {
        sourceProbeTask?.cancel()
        sourceProbeTask = nil
    }

    // MARK: - Presentation resolution pipeline

    private func refreshPresentation() {
        syncKeyboardMonitorStatus()
        let preset = currentPreset
        let physicalModifiers = currentPhysicalModifiers()
        let shiftHeld = !physicalModifiers.isDisjoint(with: JISKeyTable.shiftModifierKeyCodes)
        let device = currentKarabinerDeviceInfo()
        let heldKeyCodes = Set(heldStandardUsages.compactMap { JISKeyTable.keyCode(forHIDUsage: $0) })
        var newPresentations: [KeyPresentation] = []
        var newLayerStatus: LayerStatus

        if activeLayoutID == .cornixLP42 {
            let keymap = currentCornixKeymap()
            let resolver = VialLayerResolver(keymap: keymap)
            let status = cornixLayerState.effectiveLayer(resolver: resolver)
            newLayerStatus = status

            let rawHoldSources = cornixLayerState.layerHoldSourcePositions(
                resolver: resolver,
                activeLayer: status.index
            )
            let rawModeActive = cornixHIDMonitoringEnabled && rawHIDConnected

            var pressedIDs = Set<String>()
            if rawModeActive {
                for key in preset.keys {
                    if let matrix = key.matrix, cornixLayerState.rawHeldPositions.contains(matrix) {
                        pressedIDs.insert(key.id)
                    }
                }
            } else {
                // Reverse lookup standard HID outputs against the current layer so
                // key highlights still work over BLE when Raw HID is unavailable.
                for key in preset.keys {
                    let qmk = QMKKeycodeInterpreter.presentation(
                        for: resolver.keycode(for: key, layer: status.index),
                        shifted: shiftHeld
                    )
                    if qmk.isHoldLayer || qmk.isTransparent || qmk.isDisabled { continue }
                    if let output = qmk.outputKeyCode, heldKeyCodes.contains(output) {
                        pressedIDs.insert(key.id)
                    }
                }
            }
            if isPreviewMode {
                pressedIDs.formUnion(previewPressedKeyIDs)
            }

            for key in preset.keys {
                var rawCode = resolver.keycode(for: key, layer: status.index)
                if let matrix = key.matrix,
                   rawHoldSources.contains(matrix),
                   let holdCode = resolver.holdSourceKeycode(at: matrix, activeLayer: status.index) {
                    // Keep the held LT/MO key's tap label and layer badge visible
                    // even when the active layer stores KC_NO at that cell.
                    rawCode = holdCode
                }
                let qmk = QMKKeycodeInterpreter.presentation(for: rawCode, shifted: shiftHeld)
                let isPressed = pressedIDs.contains(key.id)
                let isRawHoldSource = key.matrix.map { rawHoldSources.contains($0) } ?? false
                var mainLabel = qmk.mainLabel
                var sublabel = qmk.sublabel
                var layerTarget = qmk.layerTarget
                var disabled = qmk.isDisabled || qmk.isTransparent
                var isLayerSource = isRawHoldSource || (isPressed && qmk.isHoldLayer && qmk.layerTarget != nil)

                if qmk.isHoldLayer {
                    // Layer keys display the tap key (or MO) plus the layer badge.
                } else if disabled {
                    mainLabel = "—"
                } else if let outputKeyCode = qmk.outputKeyCode {
                    var effectiveModifiers = physicalModifiers
                    if qmk.explicitShift {
                        effectiveModifiers.insert("left_shift")
                    }
                    let resolution = karabinerResolver.resolve(
                        inputKeyCode: outputKeyCode,
                        device: device,
                        physicalModifiers: effectiveModifiers,
                        variables: karabinerState.variables
                    )
                    mainLabel = resolution.mainLabel
                    if let karabinerSublabel = resolution.sublabel {
                        sublabel = karabinerSublabel
                    }
                    if let badge = resolution.layerBadge {
                        layerTarget = badge.value
                        if isPressed { isLayerSource = true }
                    }
                    disabled = resolution.isDisabled
                    if disabled { mainLabel = "—" }
                }

                newPresentations.append(KeyPresentation(
                    keyID: key.id,
                    mainLabel: mainLabel,
                    sublabel: sublabel,
                    isPressed: isPressed,
                    isLayerActiveSource: isLayerSource,
                    isDisabled: disabled,
                    layerTarget: layerTarget
                ))
            }
        } else {
            let kbLayer = karabinerState.variables.layerStatus
                ?? LayerStatus(index: 0, name: "Base", source: .base)
            newLayerStatus = kbLayer

            var pressedIDs = Set<String>()
            for key in preset.keys where key.defaultCode != "touch_id" {
                if heldKeyCodes.contains(key.defaultCode) {
                    pressedIDs.insert(key.id)
                }
            }
            if isPreviewMode {
                pressedIDs.formUnion(previewPressedKeyIDs)
            }

            for key in preset.keys {
                let resolution = karabinerResolver.resolve(
                    inputKeyCode: key.defaultCode,
                    device: device,
                    physicalModifiers: physicalModifiers,
                    variables: karabinerState.variables
                )
                let isPressed = pressedIDs.contains(key.id)
                let disabled = resolution.isDisabled || key.defaultCode == "touch_id"
                let isLayerSource = isPressed && resolution.layerBadge != nil
                newPresentations.append(KeyPresentation(
                    keyID: key.id,
                    mainLabel: disabled && key.defaultCode == "touch_id" ? "Touch ID" : resolution.mainLabel,
                    sublabel: resolution.sublabel,
                    isPressed: isPressed,
                    isLayerActiveSource: isLayerSource,
                    isDisabled: disabled,
                    layerTarget: resolution.layerBadge?.value
                ))
            }
        }

        presentations = newPresentations
        layerStatus = newLayerStatus
        let visible = fadeController.isOverlayVisible || positionAdjustmentEnabled
        let changed = visible != isOverlayShown
        isOverlayShown = visible
        panelController?.updateLayout(for: currentPreset)
        if changed {
            panelController?.overlayVisibilityChanged(visible)
        }
        updateRawHIDPolling()
    }

    private func syncKeyboardMonitorStatus() {
        let text = keyboardMonitor.diagnosticsText
        if hidMonitorStatusText != text {
            hidMonitorStatusText = text
        }
    }

    // MARK: - Layer controls (manual)

    public func selectManualLayer(_ index: Int) {
        let clamped = max(0, min(index, max(0, layerCount - 1)))
        manualLayerIndex = clamped
        settings.manualLayerIndex = clamped
        cornixLayerState.selectManualLayer(clamped)
        refreshPresentation()
    }

    public func selectNextManualLayer() {
        cornixLayerState.selectManualLayer(manualLayerIndex)
        cornixLayerState.nextManualLayer()
        selectManualLayer(cornixLayerState.manualLayerIndex)
    }

    public func selectPreviousManualLayer() {
        cornixLayerState.selectManualLayer(manualLayerIndex)
        cornixLayerState.previousManualLayer()
        selectManualLayer(cornixLayerState.manualLayerIndex)
    }

    // MARK: - Fade delay

    public func setFadeOutDelay(_ delay: TimeInterval) {
        let clamped = max(0.1, delay)
        fadeOutDelay = clamped
        settings.fadeOutDelay = clamped
        fadeController.setDelay(clamped)
    }

    // MARK: - Position adjustment

    public func resetPositionToDefault() {
        positionStore.reset()
        panelController?.resetPositionToDefault(using: positionStore)
    }

    // MARK: - Vial keymap loading

    private func updateCornixKeymapState() {
        let keymap = currentCornixKeymap()
        layerCount = keymap.layerCount
        cornixLayerState.setLayerCount(keymap.layerCount)
        let clamped = max(0, min(manualLayerIndex, max(0, keymap.layerCount - 1)))
        manualLayerIndex = clamped
        settings.manualLayerIndex = clamped
        cornixLayerState.selectManualLayer(clamped)
        cornixLayerState.rawHeldPositions = cornixLayerState.rawHeldPositions
        refreshPresentation()
    }

    public func loadVialKeymap(from url: URL) throws {
        let data = try Data(contentsOf: url)
        let keymap = try VialKeymapParser.parse(
            data: data,
            sourceDescription: "Vial ファイル（\(url.lastPathComponent)）"
        )
        vialKeymaps[.cornixLP42] = keymap
        vialSourceText = "Vial: \(url.lastPathComponent)（\(keymap.layerCount) レイヤー）"
        settings.vialKeymapPath = url.path
        lastErrorMessage = nil
        updateCornixKeymapState()
    }

    private func loadPersistedVialKeymap(path: String) {
        do {
            let url = URL(fileURLWithPath: path)
            let data = try Data(contentsOf: url)
            let keymap = try VialKeymapParser.parse(
                data: data,
                sourceDescription: "Vial ファイル（\(url.lastPathComponent)）"
            )
            vialKeymaps[.cornixLP42] = keymap
            vialSourceText = "Vial: \(url.lastPathComponent)（\(keymap.layerCount) レイヤー）"
        } catch {
            lastErrorMessage = "保存済みの Vial ファイルを読み込めませんでした: \(error.localizedDescription)"
            vialSourceText = "内蔵プリセット（Vial 読込失敗）"
        }
    }

    public func restoreBundledVialKeymap() {
        vialKeymaps[.cornixLP42] = cornixDefaultKeymap
        settings.vialKeymapPath = nil
        vialSourceText = "内蔵プリセット"
        lastErrorMessage = nil
        updateCornixKeymapState()
    }

    public func reportVialLoadFailure(_ error: Error) {
        lastErrorMessage = "Vial キーマップ読込エラー: \(error.localizedDescription)"
    }

    // MARK: - Karabiner

    private func startKarabinerWatcher(url: URL) {
        let watcher = KarabinerConfigWatcher(fileURL: url) { [weak self] in
            self?.reloadKarabinerConfig()
        }
        watcher.start()
        karabinerWatcher = watcher
    }

    public func reloadKarabinerConfig() {
        guard let url = karabinerFileURL else { return }
        do {
            let data = try Data(contentsOf: url)
            let config = try KarabinerParser.parse(data: data)
            applyKarabinerConfig(config, statusPrefix: "Karabiner: 読込済み")
        } catch {
            karabinerStatusText = "Karabiner: 読み込み失敗（直前の設定を維持）"
            lastErrorMessage = "Karabiner 設定: \(error.localizedDescription)"
        }
    }

    public func applyKarabinerConfig(_ config: KarabinerConfig, statusPrefix: String = "Karabiner: 適用済み") {
        karabinerConfig = config
        karabinerResolver = KarabinerResolver(config: config)
        karabinerState = KarabinerState()
        standardKarabinerTokens.removeAll()
        cornixKarabinerTokens.removeAll()
        let profile = config.selectedProfile
        karabinerProfileName = profile?.name
        let rules = profile?.complexRules ?? []
        karabinerRuleCount = rules.reduce(0) { $0 + $1.manipulators.count }
        let deviceMods = profile?.deviceRules.reduce(0) { $0 + $1.simpleModifications.count } ?? 0
        let simpleMods = (profile?.simpleModifications.count ?? 0) + deviceMods
        if let profile {
            karabinerStatusText = "\(statusPrefix)（\(profile.name): \(karabinerRuleCount) manipulators, simple \(simpleMods)）"
        } else {
            karabinerStatusText = "Karabiner: プロファイルなし"
        }
        refreshPresentation()
    }

    // MARK: - Preview

    /// Dev-only preview state for visual smoke tests. It does not persist settings
    /// and never enables HID polling.
    public func configurePreview(layoutID: LayoutPresetID) {
        guard isPreviewMode else { return }
        clearHeldInputStateForLayoutSwitch()
        activeLayoutID = layoutID
        previewPressedKeyIDs = []
        if layoutID == .magicKeyboardJIS {
            heldStandardUsages = [0xE1, 0x1F] // left_shift, 2
            standardUsageCounts = [0xE1: 1, 0x1F: 1]
            previewPressedKeyIDs = ["2", "lshift"]
            cornixLayerState.setMonitoringEnabled(false)
        } else {
            heldStandardUsages = [0xE1, 0x1F, 0x1E] // left_shift, 2, 1
            standardUsageCounts = [0xE1: 1, 0x1F: 1, 0x1E: 1]
            let targetLayer = 0
            selectManualLayer(targetLayer)
            previewPressedKeyIDs = ["L01", "L03", "L30", "LT1", "R70", "RT2"]
            cornixLayerState.setMonitoringEnabled(false)
        }
        fadeController.forcePreviewVisible(true)
        panelController?.updateLayout(for: currentPreset)
        refreshPresentation()
    }
}

public extension VialKeymap {
    /// Last-resort empty keymap used only if bundled resources are unreadable.
    static let fallback: VialKeymap = {
        // swiftlint:disable:next force_try
        try! VialKeymap(layers: [[["KC_NO"]]], layerNames: ["Base"], sourceDescription: "fallback")
    }()
}
