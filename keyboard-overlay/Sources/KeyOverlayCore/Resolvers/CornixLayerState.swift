import Foundation

/// Pure layer-selection state for the Cornix LP. It combines:
/// - Vial layers inferred from held Raw HID matrix positions (when connected)
/// - optional F13–F19 fallback layers when Raw HID is unavailable
/// - manual layer mode when Raw HID monitoring is OFF or unavailable
public struct CornixLayerState: Equatable, Sendable {
    public var monitoringEnabled: Bool
    public var rawHIDConnected: Bool
    public var rawHeldPositions: Set<MatrixPosition>
    /// HID usages of currently held F13–F19 keys (mapped to 1...7).
    public var heldFallbackLayers: [UInt32: Int]
    public var fallbackFnLayerEnabled: Bool
    public var manualLayerIndex: Int
    public var layerCount: Int

    public init(
        monitoringEnabled: Bool = true,
        rawHIDConnected: Bool = false,
        rawHeldPositions: Set<MatrixPosition> = [],
        heldFallbackLayers: [UInt32: Int] = [:],
        fallbackFnLayerEnabled: Bool = true,
        manualLayerIndex: Int = 0,
        layerCount: Int = 1
    ) {
        self.monitoringEnabled = monitoringEnabled
        self.rawHIDConnected = rawHIDConnected
        self.rawHeldPositions = rawHeldPositions
        self.heldFallbackLayers = heldFallbackLayers
        self.fallbackFnLayerEnabled = fallbackFnLayerEnabled
        self.manualLayerIndex = manualLayerIndex
        self.layerCount = max(1, layerCount)
    }

    public var clampedManualLayerIndex: Int {
        max(0, min(manualLayerIndex, max(0, layerCount - 1)))
    }

    public mutating func setLayerCount(_ count: Int) {
        layerCount = max(1, count)
        manualLayerIndex = clampedManualLayerIndex
    }

    public mutating func setMonitoringEnabled(_ enabled: Bool) {
        monitoringEnabled = enabled
        if !enabled {
            rawHIDConnected = false
            rawHeldPositions.removeAll()
        }
    }

    public mutating func setRawHIDConnected(_ connected: Bool) {
        rawHIDConnected = connected
        if !connected {
            rawHeldPositions.removeAll()
        }
    }

    public mutating func updateRawMatrix(_ positions: Set<MatrixPosition>) {
        guard monitoringEnabled, rawHIDConnected else { return }
        rawHeldPositions = positions
    }

    /// Records standard-HID F13–F19 state. Only usages in the fallback table are tracked.
    public mutating func handleFallbackHIDEvent(usage: UInt32, isDown: Bool) -> Bool {
        guard let layer = JISKeyTable.fallbackLayer(forHIDUsage: usage) else { return false }
        if isDown {
            heldFallbackLayers[usage] = layer
        } else {
            heldFallbackLayers.removeValue(forKey: usage)
        }
        return true
    }

    public mutating func clearHeldKeys() {
        heldFallbackLayers.removeAll()
        rawHeldPositions.removeAll()
    }

    public mutating func selectManualLayer(_ index: Int) {
        manualLayerIndex = max(0, min(index, max(0, layerCount - 1)))
    }

    public mutating func nextManualLayer() {
        guard layerCount > 0 else { return }
        manualLayerIndex = (clampedManualLayerIndex + 1) % layerCount
    }

    public mutating func previousManualLayer() {
        guard layerCount > 0 else { return }
        let current = clampedManualLayerIndex
        manualLayerIndex = (current - 1 + layerCount) % layerCount
    }

    /// Effective layer and the source that selected it.
    public func effectiveLayer(resolver: VialLayerResolver?) -> LayerStatus {
        let resolver = resolver
        let names: (Int) -> String = { index in
            resolver?.keymap.layerName(at: index) ?? (index == 0 ? "Base" : "Layer \(index)")
        }

        if monitoringEnabled {
            if rawHIDConnected {
                let rawActive = resolver?.activeLayer(heldPositions: rawHeldPositions) ?? 0
                let clamped = max(0, min(rawActive, max(0, layerCount - 1)))
                if clamped > 0 {
                    return LayerStatus(index: clamped, name: names(clamped), source: .rawHID)
                }
                return LayerStatus(index: 0, name: names(0), source: .base)
            }

            // Raw HID is unavailable (e.g. BLE): F13–F19 fallback while held.
            if fallbackFnLayerEnabled, let highest = heldFallbackLayers.values.max() {
                let clamped = max(0, min(highest, max(0, layerCount - 1)))
                return LayerStatus(index: clamped, name: names(clamped), source: .fnKeyFallback)
            }
        }

        // Manual layer mode (HID monitoring OFF, or MONITORING ON without Raw HID).
        let manual = clampedManualLayerIndex
        return LayerStatus(index: manual, name: names(manual), source: .manual)
    }

    /// Held matrix positions that are acting as MG/LT layer-hold sources in Raw HID mode.
    public func layerHoldSourcePositions(
        resolver: VialLayerResolver?,
        activeLayer: Int
    ) -> Set<MatrixPosition> {
        guard monitoringEnabled, rawHIDConnected, let resolver else { return [] }
        return resolver.layerHoldSourcePositions(heldPositions: rawHeldPositions, activeLayer: activeLayer)
    }

    /// Manual layer changes are meaningful in manual mode (monitoring OFF or Raw HID
    /// unavailable), while F13–F19 fallback is held. The model still records manual
    /// index changes at all times so releasing the fallback/OFF returns to the pick.
    public var isManualLayerEffective: Bool {
        !monitoringEnabled || !rawHIDConnected
    }
}
