import XCTest
@testable import KeyOverlayCore

final class JISTests: XCTestCase {
    func testJISUnshiftedSymbolLabels() {
        let expected: [(String, String)] = [
            ("1", "1"), ("2", "2"), ("3", "3"), ("4", "4"), ("5", "5"),
            ("6", "6"), ("7", "7"), ("8", "8"), ("9", "9"), ("0", "0"),
            ("hyphen", "-"), ("equal_sign", "^"), ("international3", "¥"),
            ("open_bracket", "@"), ("close_bracket", "["), ("semicolon", ";"),
            ("quote", ":"), ("non_us_pound", "]"), ("international1", "\\"),
            ("comma", ","), ("period", "."), ("slash", "/")
        ]
        for (code, label) in expected {
            XCTAssertEqual(JISKeyTable.label(for: code, shifted: false), label, "plain \(code)")
        }
    }

    func testCompleteJISShiftedSymbolTable() {
        // Explicitly covers every Shift transition called out in the requirements.
        let required: [(String, String)] = [
            ("2", "\""), ("6", "&"), ("7", "'"), ("8", "("), ("9", ")"),
            ("hyphen", "="), ("equal_sign", "~"), ("international3", "|"),
            ("open_bracket", "`"), ("close_bracket", "{"), ("non_us_pound", "}"),
            ("semicolon", "+"), ("quote", "*"), ("international1", "_")
        ]
        for (code, shifted) in required {
            XCTAssertEqual(JISKeyTable.label(for: code, shifted: true), shifted, "shifted \(code)")
        }
        let rest: [(String, String)] = [
            ("1", "!"), ("3", "#"), ("4", "$"), ("5", "%"), ("0", "0"),
            ("comma", "<"), ("period", ">"), ("slash", "?")
        ]
        for (code, shifted) in rest {
            XCTAssertEqual(JISKeyTable.label(for: code, shifted: true), shifted, "shifted \(code)")
        }
    }

    func testLettersAndSpecialKeys() {
        for scalar in UnicodeScalar("a").value...UnicodeScalar("z").value {
            let letter = String(UnicodeScalar(scalar)!)
            let upper = letter.uppercased()
            XCTAssertEqual(JISKeyTable.label(for: letter, shifted: false), upper)
            XCTAssertEqual(JISKeyTable.label(for: letter, shifted: true), upper)
        }
        XCTAssertEqual(JISKeyTable.label(for: "escape", shifted: false), "Esc")
        XCTAssertEqual(JISKeyTable.label(for: "tab", shifted: false), "Tab")
        XCTAssertEqual(JISKeyTable.label(for: "return_or_enter", shifted: false), "Return")
        XCTAssertEqual(JISKeyTable.label(for: "delete_or_backspace", shifted: false), "⌫")
        XCTAssertEqual(JISKeyTable.label(for: "spacebar", shifted: false), "Space")
        XCTAssertEqual(JISKeyTable.label(for: "fn", shifted: false), "fn")
        XCTAssertEqual(JISKeyTable.label(for: "left_control", shifted: false), "⌃")
        XCTAssertEqual(JISKeyTable.label(for: "left_option", shifted: false), "⌥")
        XCTAssertEqual(JISKeyTable.label(for: "left_command", shifted: false), "⌘")
        XCTAssertEqual(JISKeyTable.label(for: "japanese_eisuu", shifted: false), "英数")
        XCTAssertEqual(JISKeyTable.label(for: "japanese_kana", shifted: false), "かな")
        XCTAssertEqual(JISKeyTable.label(for: "left_arrow", shifted: false), "←")
        XCTAssertEqual(JISKeyTable.label(for: "up_arrow", shifted: false), "↑")
        XCTAssertEqual(JISKeyTable.label(for: "down_arrow", shifted: false), "↓")
        XCTAssertEqual(JISKeyTable.label(for: "right_arrow", shifted: false), "→")
        for index in 1...12 {
            XCTAssertEqual(JISKeyTable.label(for: "f\(index)", shifted: false), "F\(index)")
        }
    }

    func testEveryMagicKeyboardDefaultCodeHasKnownLabelAndHIDUsage() throws {
        let magic = try LayoutPresetStore.loadBundled(.magicKeyboardJIS)
        for key in magic.keys {
            let legend = JISKeyTable.legend(for: key.defaultCode)
            XCTAssertNotNil(legend, "no JIS legend for \(key.id)/\(key.defaultCode)")
            if key.defaultCode == "touch_id" {
                XCTAssertNil(JISKeyTable.hidUsageByKeyCode["touch_id"])
                continue
            }
            if key.defaultCode == "fn" {
                // Apple's Fn key is not a standard USB HID keyboard usage.
                XCTAssertNil(JISKeyTable.hidUsageByKeyCode["fn"])
                continue
            }
            let usage = try XCTUnwrap(JISKeyTable.hidUsageByKeyCode[key.defaultCode], "no HID usage for \(key.defaultCode)")
            XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: usage), key.defaultCode, "usage roundtrip for \(key.id)")
            let label = JISKeyTable.label(for: key.defaultCode, shifted: false)
            XCTAssertFalse(label.isEmpty, "empty label for \(key.id)/\(key.defaultCode)")
        }
    }

    func testMagicShiftLabelsFromLayoutKeyCodes() {
        let expectations: [(String, String)] = [
            ("2", "\""), ("6", "&"), ("7", "'"), ("8", "("), ("9", ")"),
            ("hyphen", "="), ("equal_sign", "~"), ("international3", "|"),
            ("open_bracket", "`"), ("close_bracket", "{"), ("non_us_pound", "}"),
            ("semicolon", "+"), ("quote", "*"), ("international1", "_")
        ]
        for (code, expected) in expectations {
            XCTAssertEqual(JISKeyTable.label(for: code, shifted: true), expected)
        }
    }

    func testHIDUsageTableMappings() {
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0x04), "a")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0x1D), "z")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0x1E), "1")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0x1F), "2")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0x27), "0")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0x2F), "open_bracket")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0x30), "close_bracket")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0x32), "non_us_pound")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0x87), "international1")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0x89), "international3")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0xE0), "left_control")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0xE1), "left_shift")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0xE3), "left_command")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0xE7), "right_command")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0x91), "japanese_eisuu")
        XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: 0x90), "japanese_kana")
        for usage in UInt32(0x68)...UInt32(0x6E) {
            XCTAssertEqual(JISKeyTable.keyCode(forHIDUsage: usage), "f\(Int(usage - 0x68) + 13)")
        }
    }

    func testF13ToF19LayerFallbackTable() {
        for offset in 0..<7 {
            let usage = UInt32(0x68 + offset)
            XCTAssertEqual(JISKeyTable.fallbackLayer(forHIDUsage: usage), offset + 1)
        }
        XCTAssertNil(JISKeyTable.fallbackLayer(forHIDUsage: 0x67))
        XCTAssertNil(JISKeyTable.fallbackLayer(forHIDUsage: 0x6F))
    }

    func testQMKKeycodesResolveToJISCharactersNotUSCharacters() {
        // QMK's US-centric basic keycodes are translated through JIS host positions.
        let cases: [(String, String, String, String)] = [
            // qmk, plain label on JIS, shifted label on JIS, expected Karabiner code
            ("KC_2", "2", "\"", "2"),
            ("KC_6", "6", "&", "6"),
            ("KC_7", "7", "'", "7"),
            ("KC_8", "8", "(", "8"),
            ("KC_9", "9", ")", "9"),
            ("KC_MINUS", "-", "=", "hyphen"),
            ("KC_EQUAL", "^", "~", "equal_sign"),
            ("KC_LEFT_BRACKET", "@", "`", "open_bracket"),
            ("KC_RIGHT_BRACKET", "[", "{", "close_bracket"),
            ("KC_SEMICOLON", ";", "+", "semicolon"),
            ("KC_QUOTE", ":", "*", "quote"),
            ("KC_NUHS", "]", "}", "non_us_pound"),
            ("KC_INT1", "\\", "_", "international1"),
            ("KC_INT3", "¥", "|", "international3"),
            ("KC_COMMA", ",", "<", "comma"),
            ("KC_DOT", ".", ">", "period"),
            ("KC_SLASH", "/", "?", "slash")
        ]
        for (qmk, plain, shifted, keyCode) in cases {
            XCTAssertEqual(QMKKeycodeInterpreter.hidKeyCode(for: qmk), keyCode, qmk)
            let plainPresentation = QMKKeycodeInterpreter.presentation(for: qmk, shifted: false)
            XCTAssertEqual(plainPresentation.mainLabel, plain, "plain \(qmk)")
            let shiftedPresentation = QMKKeycodeInterpreter.presentation(for: qmk, shifted: true)
            XCTAssertEqual(shiftedPresentation.mainLabel, shifted, "shifted \(qmk)")
        }
    }

    func testQMKBasicAndConsumerAliases() {
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_A", shifted: false).mainLabel, "A")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_ESC", shifted: false).mainLabel, "Esc")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_ENTER", shifted: false).mainLabel, "Return")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_BSPACE", shifted: false).mainLabel, "⌫")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_SPACE", shifted: false).mainLabel, "Space")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_LEFT_SHIFT", shifted: false).mainLabel, "Shift")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_LEFT_CTRL", shifted: false).mainLabel, "⌃")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_LEFT_GUI", shifted: false).mainLabel, "⌘")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_CAPS_LOCK", shifted: false).mainLabel, "Caps")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_AUDIO_MUTE", shifted: false).mainLabel, "🔇")
        XCTAssertEqual(QMKKeycodeInterpreter.consumerKeyCode(for: "KC_AUDIO_MUTE"), "mute")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_VOLU", shifted: false).mainLabel, "🔊")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_LEFT", shifted: false).mainLabel, "←")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_RGHT", shifted: false).mainLabel, "→")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_UP", shifted: false).mainLabel, "↑")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_DOWN", shifted: false).mainLabel, "↓")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "KC_DELETE", shifted: false).mainLabel, "⌦")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "QK_KB_0", shifted: false).mainLabel, "BT0")
        XCTAssertEqual(QMKKeycodeInterpreter.presentation(for: "QK_MOUSE_BUTTON_3", shifted: false).mainLabel, "M3")
    }
}
