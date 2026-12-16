import Foundation

/// A parsed QMK/Vial keycode expression.
public enum QMKKeycodeKind: Equatable, Sendable {
    case transparent
    case none
    case basic(String)
    case momentary(layer: Int)
    case layerTap(layer: Int, tap: String)
    case modTap(tap: String, modifier: String)
    case modified(tap: String, modifiers: [String])
    case toggle(layer: Int)
    case to(layer: Int)
    case other(String)
}

public struct ParsedQMKKeycode: Equatable, Sendable {
    public let raw: String
    public let kind: QMKKeycodeKind

    public init(raw: String, kind: QMKKeycodeKind) {
        self.raw = raw
        self.kind = kind
    }

    public var isTransparent: Bool {
        kind == .transparent
    }

    public var isHoldLayer: Bool {
        switch kind {
        case .momentary, .layerTap: return true
        default: return false
        }
    }

    public var layerTarget: Int? {
        switch kind {
        case .momentary(let layer), .layerTap(let layer, _), .toggle(let layer), .to(let layer):
            return layer
        default:
            return nil
        }
    }

    /// A layer-switch badge exists only for hold-layer keys (MO/LT), never for
    /// plain Mod-Tap keys.
    public var badgeText: String? {
        guard isHoldLayer, let layer = layerTarget else { return nil }
        return "L\(layer)"
    }
}

/// Result of interpreting a QMK keycode for the overlay, before Karabiner remapping.
public struct QMKKeyPresentation: Equatable, Sendable {
    public let mainLabel: String
    public let sublabel: String?
    public let layerTarget: Int?
    public let isHoldLayer: Bool
    public let isDisabled: Bool
    public let isTransparent: Bool
    public let outputKeyCode: String?
    public let outputConsumerKeyCode: String?
    public let explicitShift: Bool

    public init(
        mainLabel: String,
        sublabel: String? = nil,
        layerTarget: Int? = nil,
        isHoldLayer: Bool = false,
        isDisabled: Bool = false,
        isTransparent: Bool = false,
        outputKeyCode: String? = nil,
        outputConsumerKeyCode: String? = nil,
        explicitShift: Bool = false
    ) {
        self.mainLabel = mainLabel
        self.sublabel = sublabel
        self.layerTarget = layerTarget
        self.isHoldLayer = isHoldLayer
        self.isDisabled = isDisabled
        self.isTransparent = isTransparent
        self.outputKeyCode = outputKeyCode
        self.outputConsumerKeyCode = outputConsumerKeyCode
        self.explicitShift = explicitShift
    }
}

public enum QMKKeycodeInterpreter {
    public static let transparentAliases: Set<String> = [
        "KC_TRNS", "KC_TRANSPARENT", "_______", "TRNS", "TRANSPARENT", "-1"
    ]
    public static let noneAliases: Set<String> = [
        "KC_NO", "XXXXXXX", "KC_NONE", "NO", "0"
    ]

    public static func parse(_ rawInput: String) -> ParsedQMKKeycode {
        let raw = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = raw.uppercased()
        if transparentAliases.contains(upper) {
            return ParsedQMKKeycode(raw: raw, kind: .transparent)
        }
        if noneAliases.contains(upper) {
            return ParsedQMKKeycode(raw: raw, kind: .none)
        }

        // MO(1) / MO1
        if let layer = parseLayerFunction(upper, names: ["MO"]) {
            return ParsedQMKKeycode(raw: raw, kind: .momentary(layer: layer))
        }
        // LT(1, KC_SPACE) and Vial's LT1(KC_SPACE)
        if let lt = parseLayerTap(upper) {
            return ParsedQMKKeycode(raw: raw, kind: .layerTap(layer: lt.layer, tap: lt.tap))
        }
        // MT(MOD_LCTL, KC_TAB) and LCTL_T(KC_TAB) style Mod-Tap.
        if let mt = parseModTap(upper) {
            return ParsedQMKKeycode(raw: raw, kind: .modTap(tap: mt.tap, modifier: mt.modifier))
        }
        // TG(1), TO(1), TT(1), DF(1)
        if let layer = parseLayerFunction(upper, names: ["TG", "TT", "DF", "OSL"]) {
            return ParsedQMKKeycode(raw: raw, kind: .toggle(layer: layer))
        }
        if let layer = parseLayerFunction(upper, names: ["TO"]) {
            return ParsedQMKKeycode(raw: raw, kind: .to(layer: layer))
        }
        // S(KC_2), LCTL(KC_A), LSFT(KC_1), etc.
        if let modified = parseModifiedWrapper(upper) {
            return ParsedQMKKeycode(raw: raw, kind: .modified(tap: modified.tap, modifiers: modified.modifiers))
        }
        if upper.hasPrefix("KC_") || upper.hasPrefix("QK_") || upper.hasPrefix("RESET") || upper.hasPrefix("BOOT") {
            return ParsedQMKKeycode(raw: raw, kind: .basic(raw))
        }
        return ParsedQMKKeycode(raw: raw, kind: .other(raw))
    }

    /// Full presentation for a QMK keycode in the overlay.
    public static func presentation(
        for rawInput: String,
        shifted: Bool,
        style: KeyboardLabelStyle = .jis
    ) -> QMKKeyPresentation {
        let parsed = parse(rawInput)
        switch parsed.kind {
        case .transparent:
            return QMKKeyPresentation(mainLabel: "—", isDisabled: false, isTransparent: true)
        case .none:
            return QMKKeyPresentation(mainLabel: "—", isDisabled: true, isTransparent: false)
        case .momentary(let layer):
            return QMKKeyPresentation(
                mainLabel: "MO",
                sublabel: "L\(layer)",
                layerTarget: layer,
                isHoldLayer: true,
                isDisabled: false
            )
        case .layerTap(let layer, let tap):
            let tapPresentation = basicPresentation(for: tap, shifted: shifted, style: style)
            return QMKKeyPresentation(
                mainLabel: tapPresentation.mainLabel,
                sublabel: "L\(layer)",
                layerTarget: layer,
                isHoldLayer: true,
                isDisabled: tapPresentation.isDisabled,
                outputKeyCode: tapPresentation.outputKeyCode,
                outputConsumerKeyCode: tapPresentation.outputConsumerKeyCode,
                explicitShift: tapPresentation.explicitShift
            )
        case .modTap(let tap, _):
            let tapPresentation = basicPresentation(for: tap, shifted: shifted, style: style)
            // Mod-Tap NEVER receives a layer badge.
            return QMKKeyPresentation(
                mainLabel: tapPresentation.mainLabel,
                sublabel: nil,
                layerTarget: nil,
                isHoldLayer: false,
                isDisabled: tapPresentation.isDisabled,
                outputKeyCode: tapPresentation.outputKeyCode,
                outputConsumerKeyCode: tapPresentation.outputConsumerKeyCode,
                explicitShift: tapPresentation.explicitShift
            )
        case .modified(let tap, let modifiers):
            let tapPresentation = basicPresentation(
                for: tap,
                shifted: shifted || modifiers.contains(where: isShiftModifier),
                style: style
            )
            return QMKKeyPresentation(
                mainLabel: tapPresentation.mainLabel,
                sublabel: nil,
                isDisabled: tapPresentation.isDisabled,
                outputKeyCode: tapPresentation.outputKeyCode,
                outputConsumerKeyCode: tapPresentation.outputConsumerKeyCode,
                explicitShift: modifiers.contains(where: isShiftModifier) || shifted
            )
        case .toggle(let layer), .to(let layer):
            return QMKKeyPresentation(mainLabel: "L\(layer)", sublabel: nil, layerTarget: layer, isHoldLayer: false)
        case .basic(let raw):
            return basicPresentation(for: raw, shifted: shifted, style: style)
        case .other(let raw):
            let label = raw.isEmpty ? "—" : raw
            return QMKKeyPresentation(mainLabel: label)
        }
    }

    /// Generic binding presentation used by the standard JIS/US and custom
    /// JSON layouts. It accepts both QMK/Vial keycodes (`KC_*`, `MO(n)`,
    /// `LT(n, kc)`, wrappers) and plain standard HID/Karabiner key-code names
    /// (`a`, `hyphen`, `left_shift`, ...). Unknown strings are displayed as
    /// literal labels, which lets custom JSON files define arbitrary legends.
    public static func genericPresentation(
        for rawInput: String,
        shifted: Bool,
        style: KeyboardLabelStyle
    ) -> QMKKeyPresentation {
        let parsed = parse(rawInput)
        if case .other(let raw) = parsed.kind {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let consumerCode: String?
            if trimmed.hasPrefix("consumer:") {
                consumerCode = String(trimmed.dropFirst("consumer:".count))
            } else if JISKeyTable.consumerLegends[trimmed] != nil {
                consumerCode = trimmed
            } else {
                consumerCode = nil
            }
            if let consumerCode {
                return QMKKeyPresentation(
                    mainLabel: JISKeyTable.label(forConsumerKeyCode: consumerCode),
                    outputConsumerKeyCode: consumerCode
                )
            }
            if StandardKeyLabelTable.hasLegend(for: trimmed, style: style) {
                return QMKKeyPresentation(
                    mainLabel: StandardKeyLabelTable.label(for: trimmed, shifted: shifted, style: style),
                    outputKeyCode: trimmed
                )
            }
            if trimmed.isEmpty {
                return QMKKeyPresentation(mainLabel: "—")
            }
            return QMKKeyPresentation(mainLabel: trimmed)
        }
        return presentation(for: rawInput, shifted: shifted, style: style)
    }

    /// Karabiner key_code for a QMK basic keycode, if it is a normal key.
    public static func hidKeyCode(for raw: String) -> String? {
        let parsed = parse(raw)
        guard case .basic(let basic) = parsed.kind else { return nil }
        return keyCodeByQMKBasicName(normalizedQMKName(basic))
    }

    public static func consumerKeyCode(for raw: String) -> String? {
        let parsed = parse(raw)
        guard case .basic(let basic) = parsed.kind else { return nil }
        return qmkConsumerByBasicName[normalizedQMKName(basic)]?.keyCode
    }

    private static func basicPresentation(
        for raw: String,
        shifted: Bool,
        style: KeyboardLabelStyle
    ) -> QMKKeyPresentation {
        let normalized = normalizedQMKName(raw)
        if let keyCode = keyCodeByQMKBasicName(normalized) {
            // Apply the user's physical Shift to the final label, except when the
            // caller already folded explicit Shift into `shifted`.
            let label = StandardKeyLabelTable.label(
                for: keyCode,
                shifted: shifted || JISKeyTable.shiftModifierKeyCodes.contains(keyCode),
                style: style
            )
            let isDisabled = keyCode == "touch_id"
            return QMKKeyPresentation(
                mainLabel: label,
                isDisabled: isDisabled,
                outputKeyCode: keyCode,
                explicitShift: shifted
            )
        }
        if let consumer = qmkConsumerByBasicName[normalized] {
            return QMKKeyPresentation(
                mainLabel: JISKeyTable.label(forConsumerKeyCode: consumer.keyCode),
                outputConsumerKeyCode: consumer.keyCode
            )
        }
        if let custom = qmkCustomLabels[normalized] {
            return QMKKeyPresentation(mainLabel: custom)
        }
        let fallback = normalized.hasPrefix("KC_") ? String(normalized.dropFirst(3)) : normalized
        return QMKKeyPresentation(mainLabel: fallback.isEmpty ? "—" : fallback)
    }

    private static func isShiftModifier(_ modifier: String) -> Bool {
        let upper = modifier.uppercased()
        return upper.contains("LSFT") || upper.contains("RSFT") || upper == "S" || upper.contains("SHIFT")
    }

    public static func normalizedQMKName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.uppercased()
    }

    private static func parseLayerFunction(_ upper: String, names: [String]) -> Int? {
        for name in names {
            if upper.hasPrefix("\(name)("), upper.hasSuffix(")") {
                let inner = upper.dropFirst(name.count + 1).dropLast()
                if let value = Int(inner.trimmingCharacters(in: .whitespaces)) {
                    return value
                }
            }
            if upper.hasPrefix(name) {
                let suffix = upper.dropFirst(name.count)
                if !suffix.isEmpty, suffix.allSatisfy(\.isNumber), let value = Int(suffix) {
                    return value
                }
            }
        }
        return nil
    }

    private static func parseLayerTap(_ upper: String) -> (layer: Int, tap: String)? {
        // LT(layer, keycode)
        if upper.hasPrefix("LT("), upper.hasSuffix(")") {
            let inner = String(upper.dropFirst(3).dropLast())
            let parts = splitTopLevelArguments(inner)
            if parts.count == 2, let layer = Int(parts[0].trimmingCharacters(in: .whitespaces)) {
                return (layer, parts[1].trimmingCharacters(in: .whitespaces))
            }
        }
        // LT1(KC_SPACE) (Vial export format)
        if upper.hasPrefix("LT"), let open = upper.firstIndex(of: "("), upper.hasSuffix(")") {
            let layerPart = upper[upper.index(upper.startIndex, offsetBy: 2)..<open]
            if !layerPart.isEmpty, layerPart.allSatisfy(\.isNumber), let layer = Int(layerPart) {
                let tapStart = upper.index(after: open)
                let tap = upper[tapStart..<upper.index(before: upper.endIndex)]
                if !tap.isEmpty {
                    return (layer, String(tap))
                }
            }
        }
        return nil
    }

    private static func parseModTap(_ upper: String) -> (tap: String, modifier: String)? {
        let aliases: [(String, String)] = [
            ("LCTL_T", "MOD_LCTL"), ("LSFT_T", "MOD_LSFT"), ("LALT_T", "MOD_LALT"), ("LGUI_T", "MOD_LGUI"),
            ("RCTL_T", "MOD_RCTL"), ("RSFT_T", "MOD_RSFT"), ("RALT_T", "MOD_RALT"), ("RGUI_T", "MOD_RGUI"),
            ("LCA_T", "MOD_LCTL|MOD_LALT"), ("LSA_T", "MOD_LSFT|MOD_LALT"), ("LCG_T", "MOD_LCTL|MOD_LGUI"),
            ("LAG_T", "MOD_LALT|MOD_LGUI"), ("ALL_T", "MOD_HYPR"), ("MEH_T", "MOD_MEH")
        ]
        for (name, modifier) in aliases {
            if upper.hasPrefix("\(name)("), upper.hasSuffix(")") {
                let tap = String(upper.dropFirst(name.count + 1).dropLast())
                return (tap.trimmingCharacters(in: .whitespaces), modifier)
            }
        }
        if upper.hasPrefix("MT("), upper.hasSuffix(")") {
            let inner = String(upper.dropFirst(3).dropLast())
            let parts = splitTopLevelArguments(inner)
            if parts.count == 2 {
                return (parts[1].trimmingCharacters(in: .whitespaces), parts[0].trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }

    private static func parseModifiedWrapper(_ upper: String) -> (modifiers: [String], tap: String)? {
        let modifiers = ["S", "LCTL", "LSFT", "LALT", "LGUI", "RCTL", "RSFT", "RALT", "RGUI", "C_S", "C_S_T"]
        for modifier in modifiers {
            if upper.hasPrefix("\(modifier)("), upper.hasSuffix(")") {
                let tap = String(upper.dropFirst(modifier.count + 1).dropLast()).trimmingCharacters(in: .whitespaces)
                return ([modifier], tap)
            }
        }
        return nil
    }

    private static func splitTopLevelArguments(_ input: String) -> [String] {
        var result: [String] = []
        var depth = 0
        var current = ""
        for char in input {
            if char == "(" { depth += 1 }
            if char == ")" { depth -= 1 }
            if char == ",", depth == 0 {
                result.append(current)
                current = ""
            } else {
                current.append(char)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    // MARK: - Basic QMK name tables

    private static func keyCodeByQMKBasicName(_ name: String) -> String? {
        qmkBasicKeyCodeMap[name]
    }

    private static let qmkBasicKeyCodeMap: [String: String] = {
        var map: [String: String] = [:]
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        for letter in letters {
            map["KC_\(letter)"] = String(letter).lowercased()
        }
        for digit in 0...9 {
            map["KC_\(digit)"] = "\(digit)"
        }
        let aliases: [String: String] = [
            "KC_ESC": "escape", "KC_ESCAPE": "escape",
            "KC_TAB": "tab",
            "KC_CAPS": "caps_lock", "KC_CAPS_LOCK": "caps_lock",
            "KC_ENT": "return_or_enter", "KC_ENTER": "return_or_enter", "KC_RETURN": "return_or_enter",
            "KC_BSPC": "delete_or_backspace", "KC_BSPACE": "delete_or_backspace", "KC_BACKSPACE": "delete_or_backspace",
            "KC_DEL": "delete_forward", "KC_DELETE": "delete_forward",
            "KC_SPC": "spacebar", "KC_SPACE": "spacebar",
            "KC_LSFT": "left_shift", "KC_LSHIFT": "left_shift", "KC_LEFT_SHIFT": "left_shift",
            "KC_RSFT": "right_shift", "KC_RSHIFT": "right_shift", "KC_RIGHT_SHIFT": "right_shift",
            "KC_LCTL": "left_control", "KC_LCTRL": "left_control", "KC_LEFT_CTRL": "left_control",
            "KC_RCTL": "right_control", "KC_RCTRL": "right_control", "KC_RIGHT_CTRL": "right_control",
            "KC_LALT": "left_option", "KC_LOPT": "left_option", "KC_LEFT_ALT": "left_option",
            "KC_RALT": "right_option", "KC_ROPT": "right_option", "KC_RIGHT_ALT": "right_option",
            "KC_LGUI": "left_command", "KC_LCMD": "left_command", "KC_LWIN": "left_command", "KC_LEFT_GUI": "left_command",
            "KC_RGUI": "right_command", "KC_RCMD": "right_command", "KC_RWIN": "right_command", "KC_RIGHT_GUI": "right_command",
            "KC_APP": "application", "KC_MENU": "application",
            "KC_MINS": "hyphen", "KC_MINUS": "hyphen",
            "KC_EQL": "equal_sign", "KC_EQUAL": "equal_sign",
            "KC_LBRC": "open_bracket", "KC_LEFT_BRACKET": "open_bracket",
            "KC_RBRC": "close_bracket", "KC_RIGHT_BRACKET": "close_bracket",
            "KC_BSLS": "backslash", "KC_BACKSLASH": "backslash",
            "KC_NUBS": "non_us_pound", "KC_NUHS": "non_us_pound", "KC_NONUS_HASH": "non_us_pound",
            "KC_SCLN": "semicolon", "KC_SEMICOLON": "semicolon",
            "KC_QUOT": "quote", "KC_QUOTE": "quote",
            "KC_GRV": "grave_accent_and_tilde", "KC_GRAVE": "grave_accent_and_tilde",
            "KC_COMM": "comma", "KC_COMMA": "comma",
            "KC_DOT": "period", "KC_PERIOD": "period",
            "KC_SLSH": "slash", "KC_SLASH": "slash",
            "KC_INT1": "international1", "KC_INT2": "international2", "KC_INT3": "international3",
            "KC_INT4": "international4", "KC_INT5": "international5",
            "KC_LNG1": "japanese_eisuu", "KC_LANG1": "japanese_eisuu",
            "KC_LNG2": "japanese_kana", "KC_LANG2": "japanese_kana",
            "KC_LEFT": "left_arrow", "KC_LEFT_ARROW": "left_arrow",
            "KC_RGHT": "right_arrow", "KC_RIGHT": "right_arrow", "KC_RIGHT_ARROW": "right_arrow",
            "KC_UP": "up_arrow", "KC_UP_ARROW": "up_arrow",
            "KC_DOWN": "down_arrow", "KC_DOWN_ARROW": "down_arrow",
            "KC_INS": "insert", "KC_INSERT": "insert",
            "KC_HOME": "home", "KC_END": "end",
            "KC_PGUP": "page_up", "KC_PAGE_UP": "page_up",
            "KC_PGDN": "page_down", "KC_PAGE_DOWN": "page_down",
            "KC_PSCR": "print_screen", "KC_PRINT_SCREEN": "print_screen",
            "KC_SCRL": "scroll_lock", "KC_SCROLL_LOCK": "scroll_lock",
            "KC_PAUS": "pause", "KC_PAUSE": "pause"
        ]
        map.merge(aliases) { _, new in new }
        for index in 1...24 {
            map["KC_F\(index)"] = "f\(index)"
        }
        return map
    }()

    private static let qmkConsumerByBasicName: [String: (keyCode: String, label: String)] = [
        "KC_MUTE": ("mute", "🔇"), "KC_AUDIO_MUTE": ("mute", "🔇"),
        "KC_VOLU": ("volume_increment", "🔊"), "KC_VOLUME_UP": ("volume_increment", "🔊"),
        "KC_VOLD": ("volume_decrement", "🔉"), "KC_VOLUME_DOWN": ("volume_decrement", "🔉"),
        "KC_MPLY": ("play_or_pause", "⏯"), "KC_MEDIA_PLAY_PAUSE": ("play_or_pause", "⏯"),
        "KC_MNXT": ("scan_next_track", "⏭"), "KC_MEDIA_NEXT_TRACK": ("scan_next_track", "⏭"),
        "KC_MPRV": ("scan_previous_track", "⏮"), "KC_MEDIA_PREV_TRACK": ("scan_previous_track", "⏮"),
        "KC_MSTP": ("stop", "⏹"), "KC_MEDIA_STOP": ("stop", "⏹"),
        "KC_EJCT": ("eject", "⏏"), "KC_MEDIA_EJECT": ("eject", "⏏"),
        "KC_BRIU": ("display_brightness_increment", "☀"), "KC_BRIGHTNESS_UP": ("display_brightness_increment", "☀"),
        "KC_BRID": ("display_brightness_decrement", "☀"), "KC_BRIGHTNESS_DOWN": ("display_brightness_decrement", "☀")
    ]

    private static let qmkCustomLabels: [String: String] = [
        "QK_BOOT": "BOOT", "QK_RESET": "RESET", "RESET": "RESET",
        "QK_KB_0": "BT0", "QK_KB_1": "BT1", "QK_KB_2": "BT2", "QK_KB_3": "KB3", "QK_KB_4": "KB4",
        "QK_MOUSE_BUTTON_1": "M1", "QK_MOUSE_BUTTON_2": "M2", "QK_MOUSE_BUTTON_3": "M3",
        "QK_MOUSE_BUTTON_4": "M4", "QK_MOUSE_BUTTON_5": "M5"
    ]
}
