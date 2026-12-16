import Foundation

/// A physical position in the switch matrix reported by QMK/Vial.
/// Encodes to/from JSON as `[row, col]`.
public struct MatrixPosition: Hashable, Codable, Sendable, CustomStringConvertible {
    public let row: Int
    public let col: Int

    public init(row: Int, col: Int) {
        self.row = row
        self.col = col
    }

    public init?(_ array: [Int]) {
        guard array.count == 2 else { return nil }
        self.row = array[0]
        self.col = array[1]
    }

    public var description: String { "\(row),\(col)" }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let values = try container.decode([Int].self)
        guard let position = MatrixPosition(values) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "matrix must contain exactly [row, col]"
            )
        }
        self = position
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode([row, col])
    }
}

/// Information about the physical keyboard that produced an input event.
public struct HIDDeviceInfo: Hashable, Codable, Sendable {
    public let vendorID: Int
    public let productID: Int
    public let productName: String
    public let manufacturer: String?
    public let transport: String?
    public let isBuiltIn: Bool
    public let locationID: Int?

    public init(
        vendorID: Int,
        productID: Int,
        productName: String,
        manufacturer: String? = nil,
        transport: String? = nil,
        isBuiltIn: Bool = false,
        locationID: Int? = nil
    ) {
        self.vendorID = vendorID
        self.productID = productID
        self.productName = productName
        self.manufacturer = manufacturer
        self.transport = transport
        self.isBuiltIn = isBuiltIn
        self.locationID = locationID
    }

    public var displayName: String {
        if productName.isEmpty {
            return String(format: "HID %04X:%04X", vendorID, productID)
        }
        return productName
    }

    /// Karabiner-Elements seizes physical keyboards and re-emits input through
    /// its virtual keyboard, so the virtual device does not identify the
    /// original physical layout.
    public var isKarabinerVirtualKeyboard: Bool {
        let lower = productName.lowercased()
        return lower.contains("karabiner") && lower.contains("virtual")
    }

    /// A synthetic device used by tests and previews.
    public static let builtInMagicKeyboard = HIDDeviceInfo(
        vendorID: 0x05AC,
        productID: 0x0342,
        productName: "Apple Internal Keyboard / Trackpad",
        manufacturer: "Apple Inc.",
        transport: "SPI",
        isBuiltIn: true
    )

    public static let cornixLP = HIDDeviceInfo(
        vendorID: 0x4C4B,
        productID: 0x4643,
        productName: "Cornix LP",
        manufacturer: "Jezail Funder",
        transport: "Bluetooth",
        isBuiltIn: false
    )
}

/// One keyboard event from the standard keyboard IOHIDManager.
public struct KeyboardHIDEvent: Equatable, Sendable {
    public let device: HIDDeviceInfo
    /// HID usage page. Standard keyboard events use `0x07` (Keyboard/Keypad).
    public let usagePage: UInt32
    /// HID usage id, e.g. `0x04` for the A key, `0x68` for F13.
    public let usage: UInt32
    public let value: Int
    public let isDown: Bool
    public let isRepeat: Bool
    public let timestamp: TimeInterval

    public init(
        device: HIDDeviceInfo,
        usagePage: UInt32 = 0x07,
        usage: UInt32,
        value: Int,
        isDown: Bool,
        isRepeat: Bool = false,
        timestamp: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.device = device
        self.usagePage = usagePage
        self.usage = usage
        self.value = value
        self.isDown = isDown
        self.isRepeat = isRepeat
        self.timestamp = timestamp
    }
}

/// A raw HID switch-matrix state snapshot for the Cornix LP.
public struct RawMatrixSnapshot: Equatable, Sendable {
    public let pressed: Set<MatrixPosition>
    public let timestamp: TimeInterval

    public init(pressed: Set<MatrixPosition>, timestamp: TimeInterval = Date().timeIntervalSince1970) {
        self.pressed = pressed
        self.timestamp = timestamp
    }
}
