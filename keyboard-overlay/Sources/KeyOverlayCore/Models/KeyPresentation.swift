import Foundation

/// Visual description of one keycap.
public struct KeyPresentation: Equatable, Sendable {
    public let keyID: String
    public let mainLabel: String
    public let sublabel: String?
    public let isPressed: Bool
    public let isLayerActiveSource: Bool
    public let isDisabled: Bool
    /// Extra information useful for accessibility and tests.
    public let layerTarget: Int?

    public init(
        keyID: String,
        mainLabel: String,
        sublabel: String? = nil,
        isPressed: Bool = false,
        isLayerActiveSource: Bool = false,
        isDisabled: Bool = false,
        layerTarget: Int? = nil
    ) {
        self.keyID = keyID
        self.mainLabel = mainLabel
        self.sublabel = sublabel
        self.isPressed = isPressed
        self.isLayerActiveSource = isLayerActiveSource
        self.isDisabled = isDisabled
        self.layerTarget = layerTarget
    }
}

/// A hold-layer badge (e.g. `L1` for Vial layers, or `L2`/`mode=1` for
/// Karabiner variable-based layers).
public struct LayerBadge: Equatable, Sendable {
    public let variableName: String?
    public let value: Int
    public let layerIndex: Int?

    public init(variableName: String? = nil, value: Int, layerIndex: Int? = nil) {
        self.variableName = variableName
        self.value = value
        self.layerIndex = layerIndex
    }

    public var displayText: String {
        if let variableName {
            let lower = variableName.lowercased()
            if lower.contains("layer") || lower.contains("レイヤー") {
                return "L\(value)"
            }
            return "\(variableName)=\(value)"
        }
        if let layerIndex {
            return "L\(layerIndex)"
        }
        return "L\(value)"
    }
}

/// What the current layer indicator in the menu should display.
public struct LayerStatus: Equatable, Sendable {
    public let index: Int
    public let name: String
    public let source: LayerSource

    public init(index: Int, name: String, source: LayerSource) {
        self.index = index
        self.name = name
        self.source = source
    }

    public var displayText: String {
        switch source {
        case .base: return "Base"
        case .vialHold: return "Vial hold"
        case .rawHID: return "Raw HID"
        case .fnKeyFallback: return "F13–F19"
        case .manual: return "手動"
        case .karabiner: return "Karabiner"
        case .binding: return "バインディング"
        }
    }
}

public enum LayerSource: String, Equatable, Sendable {
    case base
    case vialHold
    case rawHID
    case fnKeyFallback
    case manual
    case karabiner
    case binding
}

/// A pure description of what the overlay should show. This is produced by AppModel
/// (or tests) and consumed by the SwiftUI view.
public struct OverlaySnapshot: Equatable, Sendable {
    public let layout: KeyLayoutPreset
    public let presentations: [KeyPresentation]
    public let isVisible: Bool
    public let isPositionAdjustmentEnabled: Bool
    public let layerStatus: LayerStatus
    public let isPermissionGranted: Bool

    public init(
        layout: KeyLayoutPreset,
        presentations: [KeyPresentation],
        isVisible: Bool,
        isPositionAdjustmentEnabled: Bool,
        layerStatus: LayerStatus,
        isPermissionGranted: Bool
    ) {
        self.layout = layout
        self.presentations = presentations
        self.isVisible = isVisible
        self.isPositionAdjustmentEnabled = isPositionAdjustmentEnabled
        self.layerStatus = layerStatus
        self.isPermissionGranted = isPermissionGranted
    }
}
