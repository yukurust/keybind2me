import Foundation

/// Resolves QMK/Vial layers with `KC_TRNS` fallback and derives the currently active
/// layer from the set of physically held matrix positions.
public struct VialLayerResolver: Sendable {
    public let keymap: VialKeymap

    public init(keymap: VialKeymap) {
        self.keymap = keymap
    }

    /// Resolves a matrix cell at `layer`, falling back through lower layers when the
    /// cell is transparent (`KC_TRNS` / `_______`). `KC_NO` is not transparent.
    public func keycode(at position: MatrixPosition, layer: Int) -> String {
        guard keymap.layerCount > 0 else { return "KC_NO" }
        let start = max(0, min(layer, keymap.layerCount - 1))
        for candidateLayer in stride(from: start, through: 0, by: -1) {
            guard let raw = keymap.rawKeycode(layer: candidateLayer, position: position) else {
                continue
            }
            if !QMKKeycodeInterpreter.parse(raw).isTransparent {
                return raw
            }
        }
        return "KC_TRNS"
    }

    public func keycode(for key: KeyDefinition, layer: Int) -> String {
        guard let matrix = key.matrix else { return key.defaultCode }
        return keycode(at: matrix, layer: layer)
    }

    /// Computes the top active Vial layer while one or more layer keys are held.
    /// Layer keys are recognized as `MO(n)` or `LT(n, kc)` in the resolved keymap.
    public func activeLayer(heldPositions: Set<MatrixPosition>, baseLayer: Int = 0) -> Int {
        guard keymap.layerCount > 0 else { return 0 }
        var activeLayers: Set<Int> = [max(0, min(baseLayer, keymap.layerCount - 1))]
        let maxIterations = max(4, keymap.layerCount * 2 + 2)
        for _ in 0..<maxIterations {
            let top = activeLayers.max() ?? 0
            var changed = false
            for position in heldPositions {
                let code = keycode(at: position, layer: top)
                let parsed = QMKKeycodeInterpreter.parse(code)
                guard parsed.isHoldLayer, let target = parsed.layerTarget else { continue }
                guard target >= 0, target < keymap.layerCount else { continue }
                if activeLayers.insert(target).inserted {
                    changed = true
                }
            }
            if !changed { break }
        }
        return activeLayers.max() ?? 0
    }

    /// Held keys that are currently acting as hold-layer sources (MO / LT). These are
    /// highlighted distinctly from normal pressed keys.
    public func layerHoldSourcePositions(
        heldPositions: Set<MatrixPosition>,
        activeLayer: Int
    ) -> Set<MatrixPosition> {
        var result = Set<MatrixPosition>()
        for position in heldPositions {
            if isLayerHoldSource(position: position, activeLayer: activeLayer) {
                result.insert(position)
            }
        }
        return result
    }

    private func isLayerHoldSource(position: MatrixPosition, activeLayer: Int) -> Bool {
        holdSourceKeycode(at: position, activeLayer: activeLayer) != nil
    }

    /// Returns the hold-layer (MO/LT) keycode for `position` when it is acting as
    /// the source of the active layer. Real Vial keymaps (the Cornix LP's 10-layer
    /// keymap) often store KC_NO instead of KC_TRNS at the held LT/MO key's cell on
    /// the activated layer, so recover that definition from lower layers as well.
    public func holdSourceKeycode(at position: MatrixPosition, activeLayer: Int) -> String? {
        let code = keycode(at: position, layer: activeLayer)
        let parsed = QMKKeycodeInterpreter.parse(code)
        if parsed.isHoldLayer { return code }
        guard parsed.kind == .none, activeLayer > 0 else { return nil }
        for lowerLayer in stride(from: activeLayer - 1, through: 0, by: -1) {
            guard let raw = keymap.rawKeycode(layer: lowerLayer, position: position) else { continue }
            let lowerParsed = QMKKeycodeInterpreter.parse(raw)
            if lowerParsed.isTransparent || lowerParsed.kind == .none { continue }
            return lowerParsed.isHoldLayer ? raw : nil
        }
        return nil
    }

    /// Layer-hold keys are highlighted based on the layer-0 definition too, so a
    /// transparent cell in the active layer that falls back to MO/LT still counts.
    public func isLayerHoldKey(for key: KeyDefinition, activeLayer: Int) -> Bool {
        guard let matrix = key.matrix else { return false }
        return holdSourceKeycode(at: matrix, activeLayer: activeLayer) != nil
    }

    /// Full presentation of a key in the active Vial layer, before Karabiner remapping.
    public func qmkPresentation(
        for key: KeyDefinition,
        activeLayer: Int,
        shifted: Bool
    ) -> QMKKeyPresentation {
        let code = keycode(for: key, layer: activeLayer)
        return QMKKeycodeInterpreter.presentation(for: code, shifted: shifted)
    }
}
