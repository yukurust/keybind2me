import Foundation

/// Maps HID device identity to a layout preset, or respects a manual override.
public enum DeviceLayoutMatcher {
    /// Cornix LP (official/unofficial firmware) identifiers. Product-name matching
    /// handles Bluetooth devices that expose vendorID 0.
    public static let cornixVendorIDs: Set<Int> = [0x4C4B]
    public static let cornixProductIDs: Set<Int> = [0x4643]
    public static let appleVendorID = 0x05AC

    public static func match(_ device: HIDDeviceInfo) -> LayoutPresetID? {
        // A Karabiner virtual keyboard hides the real source device identity;
        // Cornix LP source detection is handled through its Raw HID matrix.
        if device.isKarabinerVirtualKeyboard {
            return nil
        }
        let name = device.productName.lowercased()
        if name.contains("cornix") {
            return .cornixLP42
        }
        if cornixVendorIDs.contains(device.vendorID) && cornixProductIDs.contains(device.productID) {
            return .cornixLP42
        }
        if name.contains("magic keyboard") || name.contains("internal keyboard") || name.contains("apple internal") {
            return .magicKeyboardJIS
        }
        if device.isBuiltIn {
            return .magicKeyboardJIS
        }
        if device.vendorID == appleVendorID {
            // Apple external keyboards (Magic Keyboard, etc.).
            if name.contains("keyboard") || name.contains("keypad") {
                return .magicKeyboardJIS
            }
        }
        return nil
    }

    /// Resolves the layout to show. Manual selection always wins; automatic mode
    /// switches to the matched preset and keeps `current` for unknown devices.
    public static func resolveLayout(
        selection: LayoutSelection,
        device: HIDDeviceInfo?,
        current: LayoutPresetID = .magicKeyboardJIS
    ) -> LayoutPresetID {
        switch selection {
        case .automatic:
            if let device, let matched = match(device) {
                return matched
            }
            return current
        case .standardJIS:
            return .standardJIS
        case .standardUS:
            return .standardUS
        case .magicKeyboardJIS:
            return .magicKeyboardJIS
        case .cornixLP42:
            return .cornixLP42
        case .custom:
            return .custom
        }
    }
}
