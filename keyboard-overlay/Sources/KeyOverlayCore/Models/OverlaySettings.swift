import Foundation

public enum LayoutSelection: String, Codable, CaseIterable, Sendable {
    case automatic
    case magicKeyboardJIS = "magic_keyboard_jis"
    /// Raw value kept as `cornix_lp_42` so an already-saved manual selection in
    /// UserDefaults continues to resolve after the layout was corrected to 48 keys.
    case cornixLP42 = "cornix_lp_42"

    public var displayName: String {
        switch self {
        case .automatic: return "自動判定"
        case .magicKeyboardJIS: return "Magic Keyboard (JIS)"
        case .cornixLP42: return "Cornix LP (48)"
        }
    }

    public var presetID: LayoutPresetID? {
        switch self {
        case .automatic: return nil
        case .magicKeyboardJIS: return .magicKeyboardJIS
        case .cornixLP42: return .cornixLP42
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
    public static let cornixHIDMonitoringEnabled = "keyoverlay.cornixHIDMonitoringEnabled"
    public static let fallbackFnLayerEnabled = "keyoverlay.fallbackFnLayerEnabled"
    public static let manualLayerIndex = "keyoverlay.manualLayerIndex"
    public static let vialKeymapPath = "keyoverlay.vialKeymapPath"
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
                return .automatic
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

    public var cornixHIDMonitoringEnabled: Bool {
        get {
            if defaults.object(forKey: SettingsKey.cornixHIDMonitoringEnabled) == nil {
                return true
            }
            return defaults.bool(forKey: SettingsKey.cornixHIDMonitoringEnabled)
        }
        nonmutating set {
            defaults.set(newValue, forKey: SettingsKey.cornixHIDMonitoringEnabled)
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
}
