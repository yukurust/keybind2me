import Foundation

public enum LayoutSelection: String, Codable, CaseIterable, Sendable {
    case automatic
    case standardJIS = "standard_jis"
    case standardUS = "standard_us"
    case magicKeyboardJIS = "magic_keyboard_jis"
    /// Raw value kept as `cornix_lp_42` so an already-saved manual selection in
    /// UserDefaults continues to resolve after the layout was corrected to 48 keys.
    case cornixLP42 = "cornix_lp_42"
    case custom = "custom"

    public var displayName: String {
        switch self {
        case .automatic: return "自動判定"
        case .standardJIS: return "標準キーボード (JIS)"
        case .standardUS: return "標準キーボード (US)"
        case .magicKeyboardJIS: return "Magic Keyboard (JIS)"
        case .cornixLP42: return "Cornix LP (48)"
        case .custom: return "カスタム JSON"
        }
    }

    public var detailName: String {
        switch self {
        case .automatic: return "接続中のキーボードに合わせて自動で切り替え"
        case .standardJIS: return "一般的な JIS 配列（Vial / Karabiner 不要）"
        case .standardUS: return "一般的な US 配列（Vial / Karabiner 不要）"
        case .magicKeyboardJIS: return "MacBook 内蔵 Magic Keyboard (JIS)"
        case .cornixLP42: return "Cornix LP（左右分割・48キー）"
        case .custom: return "読み込んだカスタムバインディング JSON"
        }
    }

    public var presetID: LayoutPresetID? {
        switch self {
        case .automatic: return nil
        case .standardJIS: return .standardJIS
        case .standardUS: return .standardUS
        case .magicKeyboardJIS: return .magicKeyboardJIS
        case .cornixLP42: return .cornixLP42
        case .custom: return .custom
        }
    }
}

public enum FadeDelayOption: Double, CaseIterable, Sendable {
    case fast = 0.8
    case standard = 1.4
    case relaxed = 2.0
    case slow = 3.0

    public var displayName: String {
        String(format: "%.1f 秒", rawValue)
    }
}

/// UserDefaults keys. Kept together so tests can use an isolated suite.
public enum SettingsKey {
    public static let layoutSelection = "keyoverlay.layoutSelection"
    public static let fadeOutDelay = "keyoverlay.fadeOutDelay"
    public static let positionX = "keyoverlay.position.x"
    public static let positionY = "keyoverlay.position.y"
    public static let positionScreenID = "keyoverlay.position.screenID"
    public static let hasStoredPosition = "keyoverlay.position.hasStored"
    /// Vial Raw HID integration (default OFF). Previously stored under
    /// `keyoverlay.cornixHIDMonitoringEnabled`; the new key makes the public
    /// default OFF even for existing installs.
    public static let vialRawHIDEnabled = "keyoverlay.vialRawHIDEnabled"
    /// Kept as a source-compatible alias for integrations that referenced the old key.
    public static let cornixHIDMonitoringEnabled = vialRawHIDEnabled
    public static let karabinerIntegrationEnabled = "keyoverlay.karabinerIntegrationEnabled"
    public static let fallbackFnLayerEnabled = "keyoverlay.fallbackFnLayerEnabled"
    public static let manualLayerIndex = "keyoverlay.manualLayerIndex"
    public static let vialKeymapPath = "keyoverlay.vialKeymapPath"
    public static let customLayoutPath = "keyoverlay.customLayoutPath"
}

/// Small wrapper that reads persisted preferences with sensible defaults.
public struct SettingsStore {
    public let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var layoutSelection: LayoutSelection {
        get {
            guard let raw = defaults.string(forKey: SettingsKey.layoutSelection),
                  let selection = LayoutSelection(rawValue: raw) else {
                return .standardJIS
            }
            return selection
        }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: SettingsKey.layoutSelection)
        }
    }

    public var fadeOutDelay: TimeInterval {
        get {
            guard defaults.object(forKey: SettingsKey.fadeOutDelay) != nil else {
                return FadeDelayOption.standard.rawValue
            }
            let value = defaults.double(forKey: SettingsKey.fadeOutDelay)
            return value > 0 ? value : FadeDelayOption.standard.rawValue
        }
        nonmutating set {
            defaults.set(max(0.1, newValue), forKey: SettingsKey.fadeOutDelay)
        }
    }

    public var vialRawHIDEnabled: Bool {
        get {
            if defaults.object(forKey: SettingsKey.vialRawHIDEnabled) == nil {
                return false
            }
            return defaults.bool(forKey: SettingsKey.vialRawHIDEnabled)
        }
        nonmutating set {
            defaults.set(newValue, forKey: SettingsKey.vialRawHIDEnabled)
        }
    }

    public var karabinerIntegrationEnabled: Bool {
        get {
            if defaults.object(forKey: SettingsKey.karabinerIntegrationEnabled) == nil {
                return false
            }
            return defaults.bool(forKey: SettingsKey.karabinerIntegrationEnabled)
        }
        nonmutating set {
            defaults.set(newValue, forKey: SettingsKey.karabinerIntegrationEnabled)
        }
    }

    public var fallbackFnLayerEnabled: Bool {
        get {
            if defaults.object(forKey: SettingsKey.fallbackFnLayerEnabled) == nil {
                return true
            }
            return defaults.bool(forKey: SettingsKey.fallbackFnLayerEnabled)
        }
        nonmutating set {
            defaults.set(newValue, forKey: SettingsKey.fallbackFnLayerEnabled)
        }
    }

    public var manualLayerIndex: Int {
        get {
            max(0, defaults.integer(forKey: SettingsKey.manualLayerIndex))
        }
        nonmutating set {
            defaults.set(max(0, newValue), forKey: SettingsKey.manualLayerIndex)
        }
    }

    public var vialKeymapPath: String? {
        get { defaults.string(forKey: SettingsKey.vialKeymapPath) }
        nonmutating set {
            if let newValue {
                defaults.set(newValue, forKey: SettingsKey.vialKeymapPath)
            } else {
                defaults.removeObject(forKey: SettingsKey.vialKeymapPath)
            }
        }
    }

    public var customLayoutPath: String? {
        get { defaults.string(forKey: SettingsKey.customLayoutPath) }
        nonmutating set {
            if let newValue {
                defaults.set(newValue, forKey: SettingsKey.customLayoutPath)
            } else {
                defaults.removeObject(forKey: SettingsKey.customLayoutPath)
            }
        }
    }
}
