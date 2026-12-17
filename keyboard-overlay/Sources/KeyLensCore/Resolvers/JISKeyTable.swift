import Foundation

/// A key's printed legend on a JIS (Japanese) keyboard: normal and Shift legends.
public struct JISLegend: Equatable, Sendable {
    public let plain: String
    public let shifted: String

    public init(plain: String, shifted: String) {
        self.plain = plain
        self.shifted = shifted
    }

    public func text(shifted: Bool) -> String {
        shifted ? self.shifted : self.plain
    }
}

/// Complete JIS label table for macOS HID / Karabiner key codes, plus helpers for
/// translating USB HID Keyboard/Keypad usage IDs into Karabiner key codes.
public enum JISKeyTable {
    /// Key codes whose Shift legends differ on a JIS keyboard.
    /// The list explicitly covers 2→", 6→&, 7→', 8→(, 9→), -→=, ^→~, ¥→|,
    /// @→`, [→{, ]→}, ;→+, :→*, ろ→_ plus all other shifted keys.
    public static let legendsByKeyCode: [String: JISLegend] = {
        var table: [String: JISLegend] = [:]
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        for letter in letters {
            let upper = String(letter).uppercased()
            table[String(letter)] = JISLegend(plain: upper, shifted: upper)
        }
        // Number row (JIS): 1!, 2", 3#, 4$, 5%, 6&, 7', 8(, 9), 0.
        let digits: [(String, String)] = [
            ("1", "!"), ("2", "\""), ("3", "#"), ("4", "$"), ("5", "%"),
            ("6", "&"), ("7", "'"), ("8", "("), ("9", ")"), ("0", "0")
        ]
        for (digit, shifted) in digits {
            table[digit] = JISLegend(plain: digit, shifted: shifted)
        }
        // Symbol row and punctuation. These are keyed by the Karabiner/HID key code
        // name, which identifies the physical key position on a JIS keyboard.
        table["hyphen"] = JISLegend(plain: "-", shifted: "=")
        table["equal_sign"] = JISLegend(plain: "^", shifted: "~")
        table["international3"] = JISLegend(plain: "¥", shifted: "|")
        table["open_bracket"] = JISLegend(plain: "@", shifted: "`")
        table["close_bracket"] = JISLegend(plain: "[", shifted: "{")
        table["semicolon"] = JISLegend(plain: ";", shifted: "+")
        table["quote"] = JISLegend(plain: ":", shifted: "*")
        table["non_us_pound"] = JISLegend(plain: "]", shifted: "}")
        table["international1"] = JISLegend(plain: "\\", shifted: "_")
        table["comma"] = JISLegend(plain: ",", shifted: "<")
        table["period"] = JISLegend(plain: ".", shifted: ">")
        table["slash"] = JISLegend(plain: "/", shifted: "?")
        table["grave_accent_and_tilde"] = JISLegend(plain: "`", shifted: "~")
        table["backslash"] = JISLegend(plain: "\\", shifted: "|")

        // Function, navigation, and modifiers.
        table["escape"] = JISLegend(plain: "Esc", shifted: "Esc")
        table["tab"] = JISLegend(plain: "Tab", shifted: "Tab")
        table["caps_lock"] = JISLegend(plain: "Caps", shifted: "Caps")
        table["return_or_enter"] = JISLegend(plain: "Return", shifted: "Return")
        table["delete_or_backspace"] = JISLegend(plain: "⌫", shifted: "⌫")
        table["delete_forward"] = JISLegend(plain: "⌦", shifted: "⌦")
        table["spacebar"] = JISLegend(plain: "Space", shifted: "Space")
        table["fn"] = JISLegend(plain: "fn", shifted: "fn")
        table["left_shift"] = JISLegend(plain: "Shift", shifted: "Shift")
        table["right_shift"] = JISLegend(plain: "Shift", shifted: "Shift")
        table["left_control"] = JISLegend(plain: "⌃", shifted: "⌃")
        table["right_control"] = JISLegend(plain: "⌃", shifted: "⌃")
        table["left_option"] = JISLegend(plain: "⌥", shifted: "⌥")
        table["right_option"] = JISLegend(plain: "⌥", shifted: "⌥")
        table["left_command"] = JISLegend(plain: "⌘", shifted: "⌘")
        table["right_command"] = JISLegend(plain: "⌘", shifted: "⌘")
        table["japanese_eisuu"] = JISLegend(plain: "英数", shifted: "英数")
        table["japanese_kana"] = JISLegend(plain: "かな", shifted: "かな")
        table["international2"] = JISLegend(plain: "かな", shifted: "かな")
        table["international4"] = JISLegend(plain: "変換", shifted: "変換")
        table["international5"] = JISLegend(plain: "無変換", shifted: "無変換")
        table["touch_id"] = JISLegend(plain: "Touch ID", shifted: "Touch ID")
        table["power"] = JISLegend(plain: "⏻", shifted: "⏻")
        table["print_screen"] = JISLegend(plain: "Print", shifted: "Print")
        table["scroll_lock"] = JISLegend(plain: "Scroll", shifted: "Scroll")
        table["pause"] = JISLegend(plain: "Pause", shifted: "Pause")
        table["insert"] = JISLegend(plain: "Insert", shifted: "Insert")
        table["home"] = JISLegend(plain: "Home", shifted: "Home")
        table["end"] = JISLegend(plain: "End", shifted: "End")
        table["page_up"] = JISLegend(plain: "PgUp", shifted: "PgUp")
        table["page_down"] = JISLegend(plain: "PgDn", shifted: "PgDn")
        table["application"] = JISLegend(plain: "Menu", shifted: "Menu")
        table["left_arrow"] = JISLegend(plain: "←", shifted: "←")
        table["right_arrow"] = JISLegend(plain: "→", shifted: "→")
        table["up_arrow"] = JISLegend(plain: "↑", shifted: "↑")
        table["down_arrow"] = JISLegend(plain: "↓", shifted: "↓")
        for index in 1...24 {
            table["f\(index)"] = JISLegend(plain: "F\(index)", shifted: "F\(index)")
        }
        // Keypad (nice-to-have for external keyboards and Karabiner remaps).
        table["keypad_num_lock"] = JISLegend(plain: "Num", shifted: "Num")
        table["keypad_slash"] = JISLegend(plain: "KP/", shifted: "KP/")
        table["keypad_asterisk"] = JISLegend(plain: "KP*", shifted: "KP*")
        table["keypad_hyphen"] = JISLegend(plain: "KP-", shifted: "KP-")
        table["keypad_plus"] = JISLegend(plain: "KP+", shifted: "KP+")
        table["keypad_enter"] = JISLegend(plain: "KP⏎", shifted: "KP⏎")
        table["keypad_period"] = JISLegend(plain: "KP.", shifted: "KP.")
        table["keypad_equal_sign"] = JISLegend(plain: "KP=", shifted: "KP=")
        for index in 0...9 {
            table["keypad_\(index)"] = JISLegend(plain: "KP\(index)", shifted: "KP\(index)")
        }
        return table
    }()

    /// Labels for Karabiner consumer_key_code values.
    public static let consumerLegends: [String: String] = [
        "scan_previous_track": "⏮",
        "scan_next_track": "⏭",
        "play_or_pause": "⏯",
        "fast_forward": "⏩",
        "rewind": "⏪",
        "stop": "⏹",
        "eject": "⏏",
        "mute": "🔇",
        "volume_increment": "🔊",
        "volume_decrement": "🔉",
        "display_brightness_increment": "☀",
        "display_brightness_decrement": "☀",
        "illumination_increment": "💡",
        "illumination_decrement": "💡",
        "menu": "Menu",
        "menu_pick": "OK",
        "menu_up": "▲",
        "menu_down": "▼",
        "menu_left": "◀",
        "menu_right": "▶",
        "snapshot": "Snap",
        "ac_search": "Search",
        "home": "Home",
        "back": "Back",
        "forward": "Forward",
        "refresh": "⟳",
        "calculator": "Calc",
        "my_computer": "PC",
        "email": "Mail",
        "www": "WWW",
        "browser_search": "Search"
    ]

    /// USB HID Keyboard/Keypad usage ID → Karabiner key_code.
    public static let keyCodeByHIDUsage: [UInt32: String] = {
        var map: [UInt32: String] = [:]
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        for (index, letter) in letters.enumerated() {
            map[UInt32(0x04 + index)] = String(letter)
        }
        for index in 0...9 {
            let digit = (index + 1) % 10
            map[UInt32(0x1E + index)] = String(digit)
        }
        let fixed: [UInt32: String] = [
            0x28: "return_or_enter",
            0x29: "escape",
            0x2A: "delete_or_backspace",
            0x2B: "tab",
            0x2C: "spacebar",
            0x2D: "hyphen",
            0x2E: "equal_sign",
            0x2F: "open_bracket",
            0x30: "close_bracket",
            0x31: "backslash",
            0x32: "non_us_pound",
            0x33: "semicolon",
            0x34: "quote",
            0x35: "grave_accent_and_tilde",
            0x36: "comma",
            0x37: "period",
            0x38: "slash",
            0x39: "caps_lock",
            0x46: "print_screen",
            0x47: "scroll_lock",
            0x48: "pause",
            0x49: "insert",
            0x4A: "home",
            0x4B: "page_up",
            0x4C: "delete_forward",
            0x4D: "end",
            0x4E: "page_down",
            0x4F: "right_arrow",
            0x50: "left_arrow",
            0x51: "down_arrow",
            0x52: "up_arrow",
            0x53: "keypad_num_lock",
            0x54: "keypad_slash",
            0x55: "keypad_asterisk",
            0x56: "keypad_hyphen",
            0x57: "keypad_plus",
            0x58: "keypad_enter",
            0x59: "keypad_1",
            0x5A: "keypad_2",
            0x5B: "keypad_3",
            0x5C: "keypad_4",
            0x5D: "keypad_5",
            0x5E: "keypad_6",
            0x5F: "keypad_7",
            0x60: "keypad_8",
            0x61: "keypad_9",
            0x62: "keypad_0",
            0x63: "keypad_period",
            0x67: "keypad_equal_sign",
            0x87: "international1",
            0x88: "international2",
            0x89: "international3",
            0x8A: "international4",
            0x8B: "international5",
            0x8C: "international6",
            0x8D: "international7",
            0x8E: "international8",
            0x8F: "international9",
            // Karabiner maps HID lang1 (0x90) to japanese_kana and lang2 (0x91) to japanese_eisuu.
            0x90: "japanese_kana",
            0x91: "japanese_eisuu",
            0xE0: "left_control",
            0xE1: "left_shift",
            0xE2: "left_option",
            0xE3: "left_command",
            0xE4: "right_control",
            0xE5: "right_shift",
            0xE6: "right_option",
            0xE7: "right_command"
        ]
        map.merge(fixed) { _, new in new }
        for index in 0..<12 {
            map[UInt32(0x3A + index)] = "f\(index + 1)"
        }
        for index in 0..<12 {
            map[UInt32(0x68 + index)] = "f\(index + 13)"
        }
        return map
    }()

    public static let hidUsageByKeyCode: [String: UInt32] = {
        Dictionary(uniqueKeysWithValues: keyCodeByHIDUsage.map { ($1, $0) })
    }()

    /// F13–F19 are used as an optional layer fallback when Raw HID is unavailable.
    public static let fallbackLayerByHIDUsage: [UInt32: Int] = [
        0x68: 1, // F13
        0x69: 2, // F14
        0x6A: 3, // F15
        0x6B: 4, // F16
        0x6C: 5, // F17
        0x6D: 6, // F18
        0x6E: 7  // F19
    ]

    public static func legend(for keyCode: String) -> JISLegend? {
        if let legend = legendsByKeyCode[keyCode] {
            return legend
        }
        // Karabiner accepts some aliases in configs.
        switch keyCode {
        case "return": return legendsByKeyCode["return_or_enter"]
        case "enter": return legendsByKeyCode["return_or_enter"]
        case "escape": return legendsByKeyCode["escape"]
        case "space": return legendsByKeyCode["spacebar"]
        case "minus": return legendsByKeyCode["hyphen"]
        case "equal": return legendsByKeyCode["equal_sign"]
        case "left_bracket": return legendsByKeyCode["open_bracket"]
        case "right_bracket": return legendsByKeyCode["close_bracket"]
        case "backtick": return legendsByKeyCode["grave_accent_and_tilde"]
        default: break
        }
        return nil
    }

    public static func label(for keyCode: String, shifted: Bool) -> String {
        if let legend = legend(for: keyCode) {
            return legend.text(shifted: shifted)
        }
        if let consumer = consumerLegends[keyCode] {
            return consumer
        }
        if keyCode.hasPrefix("consumer:") {
            return consumerLegends[String(keyCode.dropFirst("consumer:".count))] ?? String(keyCode.dropFirst("consumer:".count))
        }
        return keyCode
    }

    public static func label(forConsumerKeyCode code: String) -> String {
        consumerLegends[code] ?? code
    }

    public static func keyCode(forHIDUsage usage: UInt32) -> String? {
        keyCodeByHIDUsage[usage]
    }

    public static func fallbackLayer(forHIDUsage usage: UInt32) -> Int? {
        fallbackLayerByHIDUsage[usage]
    }

    /// Modifier flags relevant to Shift label switching.
    public static let shiftModifierKeyCodes: Set<String> = ["left_shift", "right_shift"]
    public static let modifierKeyCodes: Set<String> = [
        "left_control", "right_control", "left_shift", "right_shift",
        "left_option", "right_option", "left_command", "right_command",
        "caps_lock", "fn"
    ]
}

/// US ANSI legends for the same physical HID/Karabiner key-code names.
/// Non-character keys (modifiers, function keys, arrows, keypad) reuse the
/// shared labels from `JISKeyTable` so both layouts stay consistent.
public enum USKeyTable {
    public static let legendsByKeyCode: [String: JISLegend] = {
        var table = JISKeyTable.legendsByKeyCode
        table.merge(characterLegends) { _, new in new }
        return table
    }()

    private static let characterLegends: [String: JISLegend] = {
        var table: [String: JISLegend] = [:]
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        for letter in letters {
            let upper = String(letter).uppercased()
            table[String(letter)] = JISLegend(plain: upper, shifted: upper)
        }
        let digits: [(String, String)] = [
            ("1", "!"), ("2", "@"), ("3", "#"), ("4", "$"), ("5", "%"),
            ("6", "^"), ("7", "&"), ("8", "*"), ("9", "("), ("0", ")")
        ]
        for (digit, shifted) in digits {
            table[digit] = JISLegend(plain: digit, shifted: shifted)
        }
        table["hyphen"] = JISLegend(plain: "-", shifted: "_")
        table["equal_sign"] = JISLegend(plain: "=", shifted: "+")
        table["open_bracket"] = JISLegend(plain: "[", shifted: "{")
        table["close_bracket"] = JISLegend(plain: "]", shifted: "}")
        table["backslash"] = JISLegend(plain: "\\", shifted: "|")
        table["non_us_pound"] = JISLegend(plain: "#", shifted: "~")
        table["international1"] = JISLegend(plain: "\\", shifted: "|")
        table["international3"] = JISLegend(plain: "\\", shifted: "|")
        table["semicolon"] = JISLegend(plain: ";", shifted: ":")
        table["quote"] = JISLegend(plain: "'", shifted: "\"")
        table["grave_accent_and_tilde"] = JISLegend(plain: "`", shifted: "~")
        table["comma"] = JISLegend(plain: ",", shifted: "<")
        table["period"] = JISLegend(plain: ".", shifted: ">")
        table["slash"] = JISLegend(plain: "/", shifted: "?")
        return table
    }()

    public static func legend(for keyCode: String) -> JISLegend? {
        if let legend = legendsByKeyCode[keyCode] {
            return legend
        }
        return JISKeyTable.legend(for: keyCode)
    }

    public static func label(for keyCode: String, shifted: Bool) -> String {
        if let legend = legend(for: keyCode) {
            return legend.text(shifted: shifted)
        }
        if let consumer = JISKeyTable.consumerLegends[keyCode] {
            return consumer
        }
        if keyCode.hasPrefix("consumer:") {
            return JISKeyTable.consumerLegends[String(keyCode.dropFirst("consumer:".count))] ?? String(keyCode.dropFirst("consumer:".count))
        }
        return keyCode
    }
}

/// Chooses the printed legend table for a generic/custom layout.
public enum StandardKeyLabelTable {
    public static func label(
        for keyCode: String,
        shifted: Bool,
        style: KeyboardLabelStyle
    ) -> String {
        switch style {
        case .jis: return JISKeyTable.label(for: keyCode, shifted: shifted)
        case .us: return USKeyTable.label(for: keyCode, shifted: shifted)
        }
    }

    public static func hasLegend(for keyCode: String, style: KeyboardLabelStyle) -> Bool {
        switch style {
        case .jis: return JISKeyTable.legend(for: keyCode) != nil
        case .us: return USKeyTable.legend(for: keyCode) != nil
        }
    }
}
