import Foundation

public struct VialKeymap: Equatable, Sendable {
    /// `[layer][row][col]` of QMK/Vial keycode strings.
    public let layers: [[[String]]]
    public let layerNames: [String]
    public let rows: Int
    public let cols: Int
    public let sourceDescription: String

    public init(
        layers: [[[String]]],
        layerNames: [String]? = nil,
        sourceDescription: String = "Vial keymap"
    ) throws {
        guard let first = layers.first, let firstRow = first.first, !firstRow.isEmpty else {
            throw VialParseError.missingLayout
        }
        let cols = firstRow.count
        let rows = first.count
        guard layers.allSatisfy({ $0.count == rows && $0.allSatisfy { $0.count == cols } }) else {
            throw VialParseError.invalidLayer(-1, "layers must have a consistent rectangular matrix")
        }
        self.layers = layers
        self.rows = rows
        self.cols = cols
        if let layerNames, layerNames.count == layers.count {
            self.layerNames = layerNames
        } else {
            self.layerNames = (0..<layers.count).map { "Layer \($0)" }
        }
        self.sourceDescription = sourceDescription
    }

    public var layerCount: Int { layers.count }

    public func rawKeycode(layer: Int, position: MatrixPosition) -> String? {
        guard layer >= 0, layer < layers.count,
              position.row >= 0, position.row < rows,
              position.col >= 0, position.col < cols else {
            return nil
        }
        return layers[layer][position.row][position.col]
    }

    public func rawKeycode(layer: Int, row: Int, col: Int) -> String? {
        rawKeycode(layer: layer, position: MatrixPosition(row: row, col: col))
    }

    public func layerName(at index: Int) -> String {
        guard index >= 0, index < layerNames.count else { return "Layer \(index)" }
        return layerNames[index]
    }

    /// Builds a matrix keymap from the optional `layers` section of a layout preset.
    public static func fromPreset(_ preset: KeyLayoutPreset) -> VialKeymap? {
        guard let presetLayers = preset.layers, !presetLayers.isEmpty else { return nil }
        let positions = preset.keys.compactMap { key -> (KeyDefinition, MatrixPosition)? in
            guard let matrix = key.matrix else { return nil }
            return (key, matrix)
        }
        guard let dimensions = preset.matrixDimensions else {
            return nil
        }
        let rows = dimensions.rows
        let cols = dimensions.cols
        var matrices: [[[String]]] = []
        for layer in presetLayers {
            var matrix = [[String]](repeating: [String](repeating: "KC_NO", count: cols), count: rows)
            for (key, position) in positions where position.row < rows && position.col < cols {
                matrix[position.row][position.col] = layer.keys[key.id] ?? "KC_NO"
            }
            matrices.append(matrix)
        }
        return try? VialKeymap(
            layers: matrices,
            layerNames: presetLayers.map(\.name),
            sourceDescription: "内蔵プリセット (\(preset.name))"
        )
    }
}

public enum VialParseError: Error, LocalizedError, Equatable {
    case invalidJSON(String)
    case missingLayout
    case invalidLayer(Int, String)
    case emptyLayout

    public var errorDescription: String? {
        switch self {
        case .invalidJSON(let detail): return "Vial JSON を解析できません: \(detail)"
        case .missingLayout: return "Vial JSON に layout / layers / keymap がありません"
        case .invalidLayer(let index, let reason): return "Vial レイヤー \(index) が不正です: \(reason)"
        case .emptyLayout: return "Vial のレイアウトが空です"
        }
    }
}

/// Tolerant parser for Vial `.vil` exports. Supports:
/// - Vial GUI export: `layout` = layers of 2D matrix arrays (`[layer][row][col]`)
/// - single-layer `layout` as a 2D matrix
/// - explicit `layers` arrays
/// - `keymap` arrays (2D single layer or 3D multiple layers)
/// - numeric keycodes (0 = KC_NO, 1 = KC_TRNS, otherwise decoded 16-bit Vial keycode)
public enum VialKeymapParser {
    public static func parse(data: Data, sourceDescription: String = "Vial file") throws -> VialKeymap {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw VialParseError.invalidJSON(error.localizedDescription)
        }
        guard let root = object as? [String: Any] else {
            throw VialParseError.missingLayout
        }
        let hint = parseMatrixHint(root["matrix"])
        let layersRaw: [Any]
        if let layers = root["layers"] as? [Any] {
            layersRaw = layers
        } else if let layout = root["layout"] as? [Any] {
            layersRaw = normalizeLayoutContainer(layout, hint: hint)
        } else if let keymap = root["keymap"] as? [Any] {
            layersRaw = normalizeLayoutContainer(keymap, hint: hint)
        } else {
            throw VialParseError.missingLayout
        }
        guard !layersRaw.isEmpty else { throw VialParseError.emptyLayout }

        var matrices: [[[String]]] = []
        for (index, layerRaw) in layersRaw.enumerated() {
            let matrix = try parseLayer(layerRaw, index: index, hint: hint)
            matrices.append(matrix)
        }
        let layerNames = (root["layer_names"] as? [String])?.filter { !$0.isEmpty }
        return try VialKeymap(layers: matrices, layerNames: layerNames, sourceDescription: sourceDescription)
    }

    public static func parse(jsonString: String, sourceDescription: String = "Vial JSON") throws -> VialKeymap {
        try parse(data: Data(jsonString.utf8), sourceDescription: sourceDescription)
    }

    private static func parseMatrixHint(_ raw: Any?) -> (rows: Int, cols: Int)? {
        guard let dict = raw as? [String: Any],
              let rows = (dict["rows"] as? NSNumber)?.intValue,
              let cols = (dict["cols"] as? NSNumber)?.intValue,
              rows > 0, cols > 0 else {
            return nil
        }
        return (rows, cols)
    }

    /// Vial export layout is normally `[layer][row][col]`. When `layout` is a single
    /// 2D matrix `[row][col]`, wrap it as one layer.
    private static func normalizeLayoutContainer(
        _ array: [Any],
        hint: (rows: Int, cols: Int)?
    ) -> [Any] {
        guard let first = array.first else { return [] }
        if let firstArray = first as? [Any] {
            if firstArray.first is [Any] {
                // [layer][row][col]
                return array
            }
            if let firstInner = firstArray.first {
                if firstInner is String || firstInner is NSNumber {
                    // If a matrix hint exists and every top-level array has exactly
                    // rows*cols cells, these are flat per-layer keycode lists.
                    if let hint, hint.rows > 1 {
                        let expectedCount = hint.rows * hint.cols
                        let allFlatLayers = array.allSatisfy { item in
                            (item as? [Any])?.count == expectedCount
                        }
                        if allFlatLayers {
                            return array
                        }
                    }
                    // Treat the outer array as a single layer whose rows are the elements.
                    return [array]
                }
            }
        }
        // Flat list of scalars: treat as a single 1-row layer.
        return [array]
    }

    private static func parseLayer(
        _ raw: Any,
        index: Int,
        hint: (rows: Int, cols: Int)?
    ) throws -> [[String]] {
        // Already a 2D matrix.
        if let rows = raw as? [Any], rows.allSatisfy({ $0 is [Any] }) {
            var matrix: [[String]] = []
            for (rowIndex, rowRaw) in rows.enumerated() {
                guard let row = rowRaw as? [Any] else {
                    throw VialParseError.invalidLayer(index, "row \(rowIndex) is not an array")
                }
                matrix.append(row.map(normalizeCell))
            }
            if matrix.isEmpty { throw VialParseError.invalidLayer(index, "empty layer") }
            let widths = Set(matrix.map(\.count))
            guard widths.count == 1 else {
                throw VialParseError.invalidLayer(index, "rows have inconsistent lengths")
            }
            return matrix
        }

        // Flat array of cells: reshape using matrix hint when available.
        if let flat = raw as? [Any] {
            let cells = flat.map(normalizeCell)
            if let hint {
                guard cells.count == hint.rows * hint.cols else {
                    throw VialParseError.invalidLayer(index, "flat layer has \(cells.count) cells, expected \(hint.rows * hint.cols)")
                }
                return (0..<hint.rows).map { row in
                    Array(cells[(row * hint.cols)..<((row + 1) * hint.cols)])
                }
            }
            return [cells]
        }
        throw VialParseError.invalidLayer(index, "unsupported layer representation")
    }

    private static func normalizeCell(_ raw: Any) -> String {
        if let string = raw as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "KC_NO" : trimmed
        }
        if let number = raw as? NSNumber {
            // Distinguish booleans from numbers, then decode 16-bit Vial keycode.
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue ? "KC_NO" : "KC_NO"
            }
            let value = number.intValue
            if value < 0 { return "KC_TRNS" }
            if value <= 0xFFFF {
                return VialKeycodeDecoder.decode(UInt16(value))
            }
            return String(value)
        }
        return "KC_NO"
    }
}
