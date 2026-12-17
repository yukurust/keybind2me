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
    /// Test/injection seam for loading Karabiner config. Defaults to reading
    /// and parsing `karabinerFileURL` read-only.
    public let karabinerConfigLoader: ((URL) throws -> KarabinerConfig)?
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
    @Published public private(set) var customLayoutName: String?
    @Published public private(set) var customLayoutPathForDisplay: String?
    @Published public private(set) var hotKeyStatusText: String = "グローバルショートカット 未登録"
    /// In-memory diagnostics for distinguishing Cornix LP from Magic Keyboard
    /// behind Karabiner's virtual keyboard (and Headmouse's Raw HID seize).
    @Published public private(set) var keyboardSourceStatusText: String = "入力元判定: 未判定"
    @Published public private(set) var cornixReportDiagnosticsText: String = "Cornix BLE レポート: 連携OFF"
    @Published public private(set) var lastKeyboardInputDiagnosticsText: String = "最終入力: なし"

    /// Option: Vial Raw HID integration (Cornix LP keymap fetch, Vial unlock
    /// monitoring, Raw HID matrix layer resolution and Cornix BLE source
    /// detection). Default OFF; when OFF no Raw HID device is opened and no
    /// Vial request is sent.
    @Published public var vialRawHIDEnabled: Bool {
        didSet {
            guard oldValue != vialRawHIDEnabled else { return }
            settings.vialRawHIDEnabled = vialRawHIDEnabled
            // Turning Vial Raw HID integration ON enables Cornix LP source
            // detection, which only runs in automatic layout mode. If the
            // generic standard layout is still selected, switch to automatic
            // so Cornix LP / Magic Keyboard are detected without extra setup.
            if !oldValue, vialRawHIDEnabled,
               Self.shouldSwitchToAutomaticLayoutForVial(layoutSelection) {
                layoutSelection = .automatic
            }
            applyVialMonitoringChange()
        }
    }

    /// Source-compatible alias for the former Cornix HID monitoring toggle.
    public var cornixHIDMonitoringEnabled: Bool {
        get { vialRawHIDEnabled }
        set { vialRawHIDEnabled = newValue }
    }

    /// Option: Karabiner-Elements integration (`~/.config/karabiner/karabiner.json`
    /// watching, simple/complex remaps and variable layers). Default OFF; when
    /// OFF the file is neither monitored nor parsed.
    @Published public var karabinerIntegrationEnabled: Bool {
        didSet {
            guard oldValue != karabinerIntegrationEnabled else { return }
            settings.karabinerIntegrationEnabled = karabinerIntegrationEnabled
            applyKarabinerIntegrationChange()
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
    private var customPreset: KeyLayoutPreset?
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
        karabinerConfigLoader: ((URL) throws -> KarabinerConfig)? = nil,
        previewMode: Bool = false,
        sourceProbeDelay: TimeInterval = 0.12,
        cornixReportCounter: CornixKeyboardReportCounting? = nil
    ) {
        let store = SettingsStore(defaults: defaults)
        self.defaults = defaults
        self.settings = store
        self.isPreviewMode = previewMode
        self.karabinerFileURL = karabinerFileURL
        self.karabinerConfigLoader = karabinerConfigLoader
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

        let storedSelection = store.layoutSelection
        let selection: LayoutSelection
        if store.vialRawHIDEnabled,
           Self.shouldSwitchToAutomaticLayoutForVial(storedSelection) {
            // Existing/upgraded installs may have Vial enabled while the
            // layout choice is still the default standard JIS/US. Automatic
            // detection is required for Cornix LP behind Karabiner's virtual
            // keyboard, so normalize it on launch as well.
            selection = .automatic
            store.layoutSelection = .automatic
        } else {
            selection = storedSelection
        }
        self.layoutSelection = selection
        let initialLayout = selection.presetID ?? .standardJIS
        self.activeLayoutID = initialLayout

        let manualIndex = max(0, store.manualLayerIndex)
        self.manualLayerIndex = manualIndex
        self.layerCount = max(1, initialLayout.defaultLayerCount)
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
        self.vialRawHIDEnabled = store.vialRawHIDEnabled
        self.karabinerIntegrationEnabled = store.karabinerIntegrationEnabled
        self.fallbackFnLayerEnabled = store.fallbackFnLayerEnabled
        self.cornixLayerState = CornixLayerState(
            monitoringEnabled: store.vialRawHIDEnabled,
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
            for id in LayoutPresetID.bundledCases {
                fallback[id] = KeyLayoutPreset(
                    schemaVersion: 1,
                    presetId: id,
                    name: id.displayName,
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
               self.vialRawHIDEnabled,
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

        // Restore a previously selected custom layout. Invalid persisted files
        // fall back to the generic standard JIS layout without crashing.
        if let path = settings.customLayoutPath {
            do {
                try loadCustomLayout(from: URL(fileURLWithPath: path), persist: false, activate: false)
            } catch {
                lastErrorMessage = "保存済みのカスタムレイアウトを読み込めませんでした: \(error.localizedDescription)"
                settings.customLayoutPath = nil
                if layoutSelection == .custom || activeLayoutID == .custom {
                    layoutSelection = .standardJIS
                    activeLayoutID = .standardJIS
                }
            }
        } else if layoutSelection == .custom || activeLayoutID == .custom {
            lastErrorMessage = "カスタムレイアウトが読み込まれていません（標準 JIS に戻します）"
            layoutSelection = .standardJIS
            activeLayoutID = .standardJIS
        }

        if let path = settings.vialKeymapPath {
            loadPersistedVialKeymap(path: path)
        }

        // Keep layer counts in sync even before start().
        syncLayerStateForCurrentLayout()

        rawHIDStatusText = vialRawHIDEnabled
            ? "Raw HID 待機中"
            : "Vial Raw HID 連携 OFF（標準キーボード表示）"
        rawHIDDiagnosticsText = vialRawHIDEnabled
            ? rawHIDService.diagnosticsText
            : "Vial Raw HID 連携 OFF（未使用）"
        karabinerStatusText = karabinerIntegrationEnabled
            ? "Karabiner: 未読み込み"
            : "Karabiner: 連携OFF"
        cornixReportDiagnosticsText = vialRawHIDEnabled
            ? "Cornix BLE レポート: 未検出"
            : "Cornix BLE レポート: 連携OFF"
        refreshPresentation()
    }

    // MARK: - Lifecycle

    public func start() {
        refreshPermissions()
        if !hasStarted {
            hasStarted = true
            if vialRawHIDEnabled {
                refreshCornixSourceBaseline()
            }
            if karabinerIntegrationEnabled, let karabinerFileURL {
                reloadKarabinerConfig()
                startKarabinerWatcher(url: karabinerFileURL)
            } else if !karabinerIntegrationEnabled {
                karabinerStatusText = "Karabiner: 連携OFF"
            }
            if !isPreviewMode {
                keyboardMonitor.start()
                if vialRawHIDEnabled {
                    cornixLayerState.setMonitoringEnabled(true)
                    rawHIDService.setMonitoringEnabled(true)
                } else {
                    cornixLayerState.setMonitoringEnabled(false)
                    rawHIDStatusText = "Vial Raw HID 連携 OFF（標準キーボード表示）"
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
        if vialRawHIDEnabled {
            cornixReportCounter?.invalidate()
        }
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

    private func preset(for id: LayoutPresetID) -> KeyLayoutPreset? {
        if id == .custom {
            return customPreset
        }
        return presets[id]
    }

    public var currentPreset: KeyLayoutPreset {
        if let preset = preset(for: activeLayoutID) {
            return preset
        }
        if let standard = presets[.standardJIS] {
            return standard
        }
        return KeyLayoutPreset(
            schemaVersion: 1,
            presetId: activeLayoutID,
            name: activeLayoutID.displayName,
            description: "missing preset",
            keys: []
        )
    }

    /// True when Vial Raw HID integration is ON but the generic standard layout
    /// is still selected, which disables Cornix LP automatic detection. The
    /// settings window and menu surface this to offer a one-click switch to
    /// automatic layout.
    public var recommendsAutomaticLayoutForVial: Bool {
        vialRawHIDEnabled && Self.shouldSwitchToAutomaticLayoutForVial(layoutSelection)
    }

    private static func shouldSwitchToAutomaticLayoutForVial(_ selection: LayoutSelection) -> Bool {
        selection == .standardJIS || selection == .standardUS
    }

    public var isKarabinerWatcherActive: Bool {
        karabinerWatcher?.isWatching ?? false
    }

    public var layerNames: [String] {
        if activeLayoutID == .cornixLP42 {
            let keymap = currentCornixKeymap()
            return (0..<keymap.layerCount).map { keymap.layerName(at: $0) }
        }
        let resolver = GenericLayoutResolver(preset: currentPreset)
        return (0..<resolver.layerCount).map { resolver.layerName(at: $0) }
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
        if vialRawHIDEnabled {
            rawHIDService.setMonitoringEnabled(false)
            rawHIDService.setMonitoringEnabled(true)
        } else {
            rawHIDStatusText = "Vial Raw HID 連携 OFF（標準キーボード表示）"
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
               vialRawHIDEnabled,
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
        // Cornix BLE report-counter source detection belongs to the optional
        // Vial Raw HID integration. OFF: never sample the registry counter.
        guard vialRawHIDEnabled else {
            return (.unknown, event.device)
        }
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
        guard vialRawHIDEnabled else {
            sourceClassifier.resetBaseline(sample: nil)
            cornixReportDiagnosticsText = "Cornix BLE レポート: 連携OFF"
            return
        }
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
                sourceText = vialRawHIDEnabled
                    ? "未判定（Cornix レポートカウンタ未検出）"
                    : "未判定（Vial Raw HID 連携 OFF）"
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
        guard karabinerIntegrationEnabled, !isPreviewMode else { return }
        // When Cornix Raw HID is active, the matrix path feeds Karabiner with the
        // Vial-resolved key codes instead of the final HID output.
        if activeLayoutID == .cornixLP42 && vialRawHIDEnabled && rawHIDConnected {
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
        guard vialRawHIDEnabled else { return }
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
        guard vialRawHIDEnabled, rawHIDConnected else {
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
        if karabinerIntegrationEnabled, !isPreviewMode {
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

    private func applyVialMonitoringChange() {
        cornixLayerState.setMonitoringEnabled(vialRawHIDEnabled)
        if vialRawHIDEnabled {
            refreshCornixSourceBaseline()
            rawHIDStatusText = "Raw HID 待機中"
            if hasStarted && !isPreviewMode {
                rawHIDService.setMonitoringEnabled(true)
            }
            rawHIDDiagnosticsText = rawHIDService.diagnosticsText
        } else {
            rawHIDService.setMonitoringEnabled(false)
            releaseRawFadeTokens()
            cornixKarabinerTokens.removeAll()
            rawHIDConnected = false
            rawHIDDeviceInfo = nil
            cornixReportCounter?.invalidate()
            sourceClassifier.resetBaseline(sample: nil)
            cornixReportDiagnosticsText = "Cornix BLE レポート: 連携OFF"
            rawHIDStatusText = "Vial Raw HID 連携 OFF（標準キーボード表示）"
            rawHIDDiagnosticsText = "Vial Raw HID 連携 OFF（未使用）"
            if layoutSelection == .automatic, activeLayoutID == .cornixLP42 {
                switchActiveLayout(to: .magicKeyboardJIS, preserveHeldInput: true)
            }
        }
        updateRawHIDPolling()
        refreshPresentation()
    }

    private func updateRawHIDPolling() {
        let needsRawMatrixSourceDetection = activeLayoutID != .cornixLP42 && !hasCornixReportCounterSample
        let shouldPoll = !isPreviewMode
            && vialRawHIDEnabled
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
        guard !isPreviewMode, vialRawHIDEnabled else {
            rawHIDStatusText = vialRawHIDEnabled
                ? rawHIDStatusText
                : "Vial Raw HID 連携 OFF（標準キーボード表示）"
            refreshPresentation()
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
            if presetID == .custom, customPreset == nil {
                if let path = settings.customLayoutPath {
                    try? loadCustomLayout(from: URL(fileURLWithPath: path), persist: false, activate: false)
                }
                if customPreset == nil {
                    lastErrorMessage = "カスタムレイアウトが読み込まれていません（標準 JIS に戻します）"
                    layoutSelection = .standardJIS
                    return
                }
            }
            if activeLayoutID != presetID {
                switchActiveLayout(to: presetID)
            } else {
                refreshPresentation()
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
        guard activeLayoutID != newLayout || preset(for: newLayout) != nil else { return }
        cancelSourceProbe()
        if !preserveHeldInput {
            clearHeldInputStateForLayoutSwitch()
        }
        activeLayoutID = newLayout
        syncLayerStateForCurrentLayout()
        panelController?.updateLayout(for: currentPreset)
        updateRawHIDPolling()
        refreshPresentation()
    }

    private func syncLayerStateForCurrentLayout() {
        let count: Int
        if activeLayoutID == .cornixLP42 {
            count = currentCornixKeymap().layerCount
        } else {
            count = GenericLayoutResolver(preset: currentPreset).layerCount
        }
        layerCount = max(1, count)
        cornixLayerState.setLayerCount(layerCount)
        let clamped = max(0, min(manualLayerIndex, max(0, layerCount - 1)))
        manualLayerIndex = clamped
        settings.manualLayerIndex = clamped
        cornixLayerState.selectManualLayer(clamped)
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
                  self.vialRawHIDEnabled,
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
            let rawModeActive = vialRawHIDEnabled && rawHIDConnected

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
                } else if karabinerIntegrationEnabled, let outputKeyCode = qmk.outputKeyCode {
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
            // Generic standard JIS/US, Magic Keyboard and custom JSON layouts.
            // These work without Vial Raw HID or Karabiner; Karabiner remaps and
            // variable layers are layered on top only when that option is ON.
            let generic = GenericLayoutResolver(preset: preset)
            let layerResolution = generic.resolveLayer(
                heldUsages: heldStandardUsages,
                fallbackLayers: cornixLayerState.heldFallbackLayers,
                fallbackEnabled: fallbackFnLayerEnabled,
                manualLayer: manualLayerIndex
            )
            if karabinerIntegrationEnabled, let kbLayer = karabinerState.variables.layerStatus {
                newLayerStatus = kbLayer
            } else {
                newLayerStatus = LayerStatus(
                    index: layerResolution.layer,
                    name: layerResolution.name,
                    source: layerResolution.source
                )
            }

            var pressedIDs = generic.keyIDs(forHeldUsages: heldStandardUsages)
            if isPreviewMode {
                pressedIDs.formUnion(previewPressedKeyIDs)
            }

            for key in preset.keys {
                let qmk = generic.presentation(
                    for: key,
                    layer: layerResolution.layer,
                    shifted: shiftHeld
                )
                let isPressed = pressedIDs.contains(key.id)
                let isTouchID = key.defaultCode == "touch_id"
                var mainLabel = qmk.mainLabel
                var sublabel = qmk.sublabel
                var layerTarget = qmk.layerTarget
                var disabled = qmk.isDisabled || qmk.isTransparent
                var isLayerSource = layerResolution.holdSourceKeyIDs.contains(key.id)
                    || (isPressed && qmk.isHoldLayer && qmk.layerTarget != nil)

                if isTouchID {
                    disabled = true
                    mainLabel = "Touch ID"
                } else if qmk.isHoldLayer {
                    // Hold-layer keys keep their tap label and layer badge.
                } else if disabled {
                    mainLabel = "—"
                } else if karabinerIntegrationEnabled, let outputKeyCode = qmk.outputKeyCode {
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
        if activeLayoutID == .cornixLP42 {
            syncLayerStateForCurrentLayout()
        }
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

    // MARK: - Custom layout JSON

    /// Loads a user-defined layout from a JSON file, persists its path, and
    /// switches the overlay to it. Throws (leaving the current layout intact)
    /// when the file is unreadable or invalid.
    public func loadCustomLayout(from url: URL) throws {
        try loadCustomLayout(from: url, persist: true, activate: true)
    }

    private func loadCustomLayout(from url: URL, persist: Bool, activate: Bool) throws {
        let preset = try LayoutPresetStore.loadCustom(from: url)
        customPreset = preset
        customLayoutName = preset.name
        customLayoutPathForDisplay = persist ? url.path : (settings.customLayoutPath ?? url.path)
        if persist {
            settings.customLayoutPath = url.path
        }
        lastErrorMessage = nil
        if activate {
            layoutSelection = .custom
            if activeLayoutID != .custom {
                switchActiveLayout(to: .custom)
            } else {
                syncLayerStateForCurrentLayout()
                panelController?.updateLayout(for: currentPreset)
                refreshPresentation()
            }
        } else if activeLayoutID == .custom {
            syncLayerStateForCurrentLayout()
            panelController?.updateLayout(for: currentPreset)
            refreshPresentation()
        }
    }

    /// Clears the custom layout and returns to the generic standard JIS layout
    /// when the custom layout was active.
    public func resetCustomLayout() {
        let wasCustom = layoutSelection == .custom || activeLayoutID == .custom
        customPreset = nil
        customLayoutName = nil
        customLayoutPathForDisplay = nil
        settings.customLayoutPath = nil
        lastErrorMessage = nil
        if wasCustom {
            layoutSelection = .standardJIS
        } else {
            refreshPresentation()
        }
    }

    public func reportCustomLayoutLoadFailure(_ error: Error) {
        lastErrorMessage = "カスタムレイアウト読込エラー: \(error.localizedDescription)"
    }

    // MARK: - Karabiner

    private func applyKarabinerIntegrationChange() {
        if karabinerIntegrationEnabled {
            if let url = karabinerFileURL {
                reloadKarabinerConfig()
                startKarabinerWatcher(url: url)
            } else {
                karabinerStatusText = "Karabiner: 連携ON（設定ファイル未指定）"
            }
        } else {
            karabinerWatcher?.stop()
            karabinerWatcher = nil
            karabinerConfig = .empty
            karabinerResolver = KarabinerResolver(config: .empty)
            karabinerState = KarabinerState()
            standardKarabinerTokens.removeAll()
            cornixKarabinerTokens.removeAll()
            karabinerProfileName = nil
            karabinerRuleCount = 0
            karabinerStatusText = "Karabiner: 連携OFF"
        }
        refreshPresentation()
    }

    private func startKarabinerWatcher(url: URL) {
        guard karabinerWatcher == nil else { return }
        let watcher = KarabinerConfigWatcher(fileURL: url) { [weak self] in
            self?.reloadKarabinerConfig()
        }
        watcher.start()
        karabinerWatcher = watcher
    }

    public func reloadKarabinerConfig() {
        guard karabinerIntegrationEnabled else {
            karabinerStatusText = "Karabiner: 連携OFF"
            return
        }
        guard let url = karabinerFileURL else {
            karabinerStatusText = "Karabiner: 連携ON（設定ファイル未指定）"
            return
        }
        do {
            let config: KarabinerConfig
            if let karabinerConfigLoader {
                config = try karabinerConfigLoader(url)
            } else {
                let data = try Data(contentsOf: url)
                config = try KarabinerParser.parse(data: data)
            }
            applyKarabinerConfig(config, statusPrefix: "Karabiner: 読込済み")
        } catch {
            karabinerStatusText = "Karabiner: 読み込み失敗（直前の設定を維持）"
            lastErrorMessage = "Karabiner 設定: \(error.localizedDescription)"
        }
    }

    public func applyKarabinerConfig(_ config: KarabinerConfig, statusPrefix: String = "Karabiner: 適用済み") {
        guard karabinerIntegrationEnabled else { return }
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
        if layoutID == .custom, customPreset == nil,
           let url = LayoutPresetStore.exampleCustomLayoutURL() {
            try? loadCustomLayout(from: url, persist: false, activate: false)
        }
        selectManualLayer(0)
        if layoutID == .cornixLP42 {
            // Cornix preview: show the base Vial layer with a few highlighted keys.
            heldStandardUsages = [0xE1, 0x1F, 0x1E] // left_shift, 2, 1
            standardUsageCounts = [0xE1: 1, 0x1F: 1, 0x1E: 1]
            previewPressedKeyIDs = ["L01", "L03", "L30", "LT1", "R70", "RT2"]
            cornixLayerState.setMonitoringEnabled(false)
        } else if layoutID == .custom {
            // The bundled example activates layer 1 through a held F13 key.
            heldStandardUsages = [0x68]
            standardUsageCounts = [0x68: 1]
            previewPressedKeyIDs = ["k00", "k01"]
            cornixLayerState.setMonitoringEnabled(false)
        } else {
            // Standard JIS/US and Magic previews: hold Shift + 2 to demonstrate
            // shifted legends and keycap highlights.
            heldStandardUsages = [0xE1, 0x1F] // left_shift, 2
            standardUsageCounts = [0xE1: 1, 0x1F: 1]
            previewPressedKeyIDs = ["2", "lshift"]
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
