import Foundation

/// Pure encoders/decoders for the VIA/Vial Raw HID protocol (Usage Page 0xFF60,
/// Usage 0x61). Kept free of IOKit so they can be unit-tested.
public enum VialProtocol {
    public static let reportLength = 32
    public static let bufferFetchChunk = 28

    public static let commandViaGetProtocolVersion: UInt8 = 0x01
    public static let commandViaGetKeyboardValue: UInt8 = 0x02
    public static let commandViaSetKeyboardValue: UInt8 = 0x03
    public static let commandViaGetKeycode: UInt8 = 0x04
    public static let commandViaSetKeycode: UInt8 = 0x05
    public static let commandViaGetLayerCount: UInt8 = 0x11
    public static let commandViaKeymapGetBuffer: UInt8 = 0x12
    public static let commandViaVialPrefix: UInt8 = 0xFE
    public static let viaSwitchMatrixState: UInt8 = 0x03
    public static let vialGetUnlockStatus: UInt8 = 0x05
    public static let vialUnlockStart: UInt8 = 0x06
    public static let vialUnlockPoll: UInt8 = 0x07

    public static func paddedReport(_ bytes: [UInt8]) -> [UInt8] {
        var report = Array(bytes.prefix(reportLength))
        if report.count < reportLength {
            report.append(contentsOf: [UInt8](repeating: 0, count: reportLength - report.count))
        }
        return report
    }

    public static func getLayerCountRequest() -> [UInt8] {
        paddedReport([commandViaGetLayerCount])
    }

    public static func keymapGetBufferRequest(offset: Int, size: Int) -> [UInt8] {
        let clampedOffset = max(0, min(offset, 0xFFFF))
        let clampedSize = max(0, min(size, bufferFetchChunk))
        return paddedReport([
            commandViaKeymapGetBuffer,
            UInt8((clampedOffset >> 8) & 0xFF),
            UInt8(clampedOffset & 0xFF),
            UInt8(clampedSize)
        ])
    }

    public static func matrixPollRequest() -> [UInt8] {
        paddedReport([commandViaGetKeyboardValue, viaSwitchMatrixState])
    }

    /// Vial `fe 05` get-unlock-status request. KeyOverlay never starts the unlock
    /// flow (`fe 06` / `fe 07`) itself; Headmouse prompts and performs the
    /// physical A + S hold, while KeyOverlay only observes the unlock state.
    public static func vialUnlockStatusRequest() -> [UInt8] {
        paddedReport([commandViaVialPrefix, vialGetUnlockStatus])
    }

    /// What kind of reply a pending request expects. Other clients (for example
    /// Headmouse) may poll the same non-exclusive Raw HID interface, so replies
    /// from their commands can arrive while our request is pending. Matching the
    /// expected header / value id / length lets the transport ignore those
    /// unrelated broadcasts instead of completing our request with them.
    public enum ResponseExpectation: Equatable, Sendable {
        case any
        case unlockStatus
        case layerCount
        case keymapChunk(offset: Int)
        case matrix(rows: Int, cols: Int)
    }

    public static func matchesResponse(_ report: [UInt8], expectation: ResponseExpectation) -> Bool {
        switch expectation {
        case .any:
            return true
        case .unlockStatus:
            // Vial unlock status/ poll replies start `[unlocked, in_progress, ...]`.
            guard report.count >= 2 else { return false }
            return report[0] <= 1 && report[1] <= 1
        case .layerCount:
            return report.count >= 2 && report[0] == commandViaGetLayerCount
        case .keymapChunk(let offset):
            guard report.count >= 4, report[0] == commandViaKeymapGetBuffer else { return false }
            let responseOffset = Int(report[1]) << 8 | Int(report[2])
            let size = Int(report[3])
            return responseOffset == offset
                && size > 0
                && size <= bufferFetchChunk
                && report.count >= 4 + size
        case .matrix(let rows, let cols):
            guard rows > 0, cols > 0 else { return false }
            let required = matrixPollResponseLength(rows: rows, cols: cols)
            return report.count >= required
                && report[0] == commandViaGetKeyboardValue
                && report[1] == viaSwitchMatrixState
        }
    }

    /// VIA_GET_LAYER_COUNT response: `[0x11, layerCount, ...]`.
    public static func decodeLayerCount(report: [UInt8]) -> Int? {
        guard report.count >= 2, report[0] == commandViaGetLayerCount else { return nil }
        let count = Int(report[1])
        return count > 0 ? count : nil
    }

    /// VIA_KEYMAP_GET_BUFFER response: `[0x12, offsetHi, offsetLo, size, data...]`.
    public static func decodeKeymapChunk(
        report: [UInt8],
        requestedSize: Int,
        expectedOffset: Int? = nil
    ) -> [UInt8]? {
        guard report.count >= 4, report[0] == commandViaKeymapGetBuffer else { return nil }
        let responseOffset = Int(report[1]) << 8 | Int(report[2])
        if let expectedOffset, responseOffset != expectedOffset { return nil }
        let size = Int(report[3])
        guard size > 0, report.count >= 4 + size else { return nil }
        let expected = min(max(0, requestedSize), bufferFetchChunk)
        guard size <= expected || expected == 0, size <= bufferFetchChunk else { return nil }
        return Array(report[4..<(4 + size)])
    }

    /// Decodes VIA_SWITCH_MATRIX_STATE. Byte 0 is command (0x02), byte 1 is 0x03,
    /// then row bitfields follow (same bit order as Vial's matrix tester).
    public static func decodeMatrixState(report: [UInt8], rows: Int, cols: Int) -> Set<MatrixPosition> {
        guard rows > 0, cols > 0 else { return [] }
        guard report.count >= 2,
              report[0] == commandViaGetKeyboardValue,
              report[1] == viaSwitchMatrixState else {
            return []
        }
        let rowSize = (cols + 7) / 8
        guard report.count >= 2 + rows * rowSize else { return [] }
        var pressed = Set<MatrixPosition>()
        for row in 0..<rows {
            let rowStart = 2 + row * rowSize
            let rowData = Array(report[rowStart..<(rowStart + rowSize)])
            for col in 0..<cols {
                let byteIndex = rowSize - 1 - (col / 8)
                let bit = col % 8
                if (rowData[byteIndex] >> bit) & 1 == 1 {
                    pressed.insert(MatrixPosition(row: row, col: col))
                }
            }
        }
        return pressed
    }

    public static func matrixPollResponseLength(rows: Int, cols: Int) -> Int {
        2 + rows * ((cols + 7) / 8)
    }

    /// Reply to Vial's `fe 05` get-unlock-status command:
    /// `[unlocked, in_progress, row, col, row, col, ..., 0xFF, 0xFF, ...]`.
    public struct UnlockStatus: Equatable, Sendable {
        public let unlocked: Bool
        public let inProgress: Bool
        public let combo: [MatrixPosition]

        public init(unlocked: Bool, inProgress: Bool = false, combo: [MatrixPosition] = []) {
            self.unlocked = unlocked
            self.inProgress = inProgress
            self.combo = combo
        }

        public var comboText: String {
            guard !combo.isEmpty else { return "A + S" }
            return combo.map { position in
                switch (position.row, position.col) {
                case (1, 1): return "A"
                case (1, 2): return "S"
                default: return "row \(position.row) col \(position.col)"
                }
            }.joined(separator: " + ")
        }
    }

    public static func decodeUnlockStatus(report: [UInt8]) -> UnlockStatus? {
        guard report.count >= 2, report[0] <= 1, report[1] <= 1 else { return nil }
        var combo: [MatrixPosition] = []
        var index = 2
        while index + 1 < report.count {
            let row = Int(report[index])
            let col = Int(report[index + 1])
            if row == 0xFF || col == 0xFF { break }
            guard row < 30, col < 8 else { break }
            combo.append(MatrixPosition(row: row, col: col))
            index += 2
        }
        return UnlockStatus(unlocked: report[0] == 1, inProgress: report[1] == 1, combo: combo)
    }

    /// Decodes a full big-endian VIA/Vial keymap buffer into layer matrices of
    /// QMK/Vial keycode strings.
    public static func decodeKeymap(
        layers: Int,
        rows: Int,
        cols: Int,
        data: [UInt8]
    ) -> [[[String]]]? {
        guard layers > 0, rows > 0, cols > 0 else { return nil }
        let required = layers * rows * cols * 2
        guard data.count >= required else { return nil }
        var result: [[[String]]] = []
        for layer in 0..<layers {
            var matrix: [[String]] = []
            for row in 0..<rows {
                var rowValues: [String] = []
                for col in 0..<cols {
                    let offset = ((layer * rows * cols) + (row * cols) + col) * 2
                    let value = UInt16(data[offset]) << 8 | UInt16(data[offset + 1])
                    rowValues.append(VialKeycodeDecoder.decode(value))
                }
                matrix.append(rowValues)
            }
            result.append(matrix)
        }
        return result
    }
}

/// Converts a 16-bit VIA/Vial keycode value into a readable QMK/Vial expression
/// (e.g. `KC_A`, `MO(1)`, `LT(2, KC_SPACE)`).
public enum VialKeycodeDecoder {
    public static func decode(_ value: UInt16) -> String {
        if value == 0 { return "KC_NO" }
        if value == 1 { return "KC_TRNS" }
        if value < 0x0100 {
            return basicKeycode(value) ?? String(format: "0x%04X", value)
        }
        let high = value & 0xFF00
        let low = value & 0x00FF

        // QK_LAYER_TAP: 0x4000 | (layer << 8) | keycode
        if (0x4000...0x4FFF).contains(value) {
            if let tap = basicKeycode(low) {
                let layer = Int((value >> 8) & 0x0F)
                return "LT(\(layer), \(tap))"
            }
        }
        // QK_MOMENTARY: 0x5220 + layer
        if (0x5220...0x522F).contains(value) {
            return "MO(\(Int(value - 0x5220)))"
        }
        // QK_TOGGLE_LAYER: 0x5260 + layer
        if (0x5260...0x526F).contains(value) {
            return "TG(\(Int(value - 0x5260)))"
        }
        // QK_LAYER_TAP_TOGGLE: 0x52C0 + layer
        if (0x52C0...0x52CF).contains(value) {
            return "TT(\(Int(value - 0x52C0)))"
        }
        // QK_TO: 0x5200 + layer
        if (0x5200...0x520F).contains(value) {
            return "TO(\(Int(value - 0x5200)))"
        }
        // QK_ONE_SHOT_LAYER: 0x5280 + layer
        if (0x5280...0x528F).contains(value) {
            return "OSL(\(Int(value - 0x5280)))"
        }
        if let prefix = modTapPrefixes[high], let tap = basicKeycode(low) {
            return "\(prefix)(\(tap))"
        }
        if high == 0x2000, let tap = basicKeycode(low) {
            return "MT(MOD_LCTL | MOD_LSFT, \(tap))"
        }
        // Modifier wrappers (e.g. LCTL(kc) = 0x0100 | kc).
        if let wrapper = modifierWrappers[high], let tap = basicKeycode(low) {
            return "\(wrapper)(\(tap))"
        }
        return String(format: "0x%04X", value)
    }

    private static let modTapPrefixes: [UInt16: String] = [
        0x2100: "LCTL_T", 0x2200: "LSFT_T", 0x2400: "LALT_T", 0x2800: "LGUI_T",
        0x3100: "RCTL_T", 0x3200: "RSFT_T", 0x3400: "RALT_T", 0x3800: "RGUI_T"
    ]

    private static let modifierWrappers: [UInt16: String] = [
        0x0100: "LCTL", 0x0200: "LSFT", 0x0400: "LALT", 0x0800: "LGUI",
        0x1100: "RCTL", 0x1200: "RSFT", 0x1400: "RALT", 0x1800: "RGUI"
    ]

    private static let fixedBasicNames: [UInt16: String] = [
        0x28: "KC_ENT", 0x29: "KC_ESC", 0x2A: "KC_BSPC", 0x2B: "KC_TAB", 0x2C: "KC_SPC",
        0x2D: "KC_MINS", 0x2E: "KC_EQL", 0x2F: "KC_LBRC", 0x30: "KC_RBRC", 0x31: "KC_BSLS",
        0x32: "KC_NUHS", 0x33: "KC_SCLN", 0x34: "KC_QUOT", 0x35: "KC_GRV", 0x36: "KC_COMM",
        0x37: "KC_DOT", 0x38: "KC_SLSH", 0x39: "KC_CAPS", 0x49: "KC_INS", 0x4A: "KC_HOME",
        0x4B: "KC_PGUP", 0x4C: "KC_DEL", 0x4D: "KC_END", 0x4E: "KC_PGDN", 0x4F: "KC_RGHT",
        0x50: "KC_LEFT", 0x51: "KC_DOWN", 0x52: "KC_UP", 0x68: "KC_F13", 0x69: "KC_F14",
        0x6A: "KC_F15", 0x6B: "KC_F16", 0x6C: "KC_F17", 0x6D: "KC_F18", 0x6E: "KC_F19",
        0x87: "KC_INT1", 0x88: "KC_INT2", 0x89: "KC_INT3", 0x8A: "KC_INT4", 0x8B: "KC_INT5",
        0xE0: "KC_LCTL", 0xE1: "KC_LSFT", 0xE2: "KC_LALT", 0xE3: "KC_LGUI",
        0xE4: "KC_RCTL", 0xE5: "KC_RSFT", 0xE6: "KC_RALT", 0xE7: "KC_RGUI"
    ]

    public static func basicKeycode(_ value: UInt16) -> String? {
        if (0x04...0x1D).contains(value) {
            let index = Int(value - 0x04)
            let letter = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")[index]
            return "KC_\(letter)"
        }
        if (0x1E...0x27).contains(value) {
            let digit = (Int(value - 0x1E) + 1) % 10
            return "KC_\(digit)"
        }
        if (0x3A...0x45).contains(value) {
            return "KC_F\(Int(value - 0x3A) + 1)"
        }
        return fixedBasicNames[value]
    }
}
