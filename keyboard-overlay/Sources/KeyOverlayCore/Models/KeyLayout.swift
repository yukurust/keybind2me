import CoreGraphics
import Foundation

/// Legend table used when rendering key labels for a generic/custom layout.
/// Standard JIS and US layouts share the same physical HID key codes; only the
/// printed legends differ.
public enum KeyboardLabelStyle: String, Codable, Sendable, CaseIterable {
    case jis
    case us
}

public enum KeyShape: String, Codable, Sendable, CaseIterable {
    case rect
    /// The closed reverse-L shaped JIS Return key. Drawn as a single Shape.
    case jisEnter = "jis_enter"
}

public struct KeyDefinition: Codable, Hashable, Sendable {
    public let id: String
    public let matrix: MatrixPosition?
    public let x: Double
    public let y: Double
    public let w: Double
    public let h: Double
    public let r: Double
    public let rx: Double
    public let ry: Double
    public let shape: KeyShape
    public let defaultCode: String
    /// Optional physical USB HID Keyboard/Keypad usage that activates this key.
    /// Useful for custom bindings whose base `defaultCode` is an action such as
    /// `MO(1)` rather than a printable HID key code.
    public let hidUsage: UInt32?

    public init(
        id: String,
        matrix: MatrixPosition? = nil,
        x: Double,
        y: Double,
        w: Double = 1,
        h: Double = 1,
        r: Double = 0,
        rx: Double = 0,
        ry: Double = 0,
        shape: KeyShape = .rect,
        defaultCode: String,
        hidUsage: UInt32? = nil
    ) {
        self.id = id
        self.matrix = matrix
        self.x = x
        self.y = y
        self.w = w
        self.h = h
        self.r = r
        self.rx = rx
        self.ry = ry
        self.shape = shape
        self.defaultCode = defaultCode
        self.hidUsage = hidUsage
    }

    private enum CodingKeys: String, CodingKey {
        case id, matrix, x, y, w, h, r, rx, ry, shape, defaultCode, hidUsage
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.matrix = try container.decodeIfPresent(MatrixPosition.self, forKey: .matrix)
        self.x = try container.decode(Double.self, forKey: .x)
        self.y = try container.decode(Double.self, forKey: .y)
        self.w = try container.decode(Double.self, forKey: .w)
        self.h = try container.decode(Double.self, forKey: .h)
        self.r = try container.decodeIfPresent(Double.self, forKey: .r) ?? 0
        self.rx = try container.decodeIfPresent(Double.self, forKey: .rx) ?? 0
        self.ry = try container.decodeIfPresent(Double.self, forKey: .ry) ?? 0
        self.shape = try container.decodeIfPresent(KeyShape.self, forKey: .shape) ?? .rect
        self.defaultCode = try container.decode(String.self, forKey: .defaultCode)
        self.hidUsage = try container.decodeIfPresent(UInt32.self, forKey: .hidUsage)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(matrix, forKey: .matrix)
        try container.encode(x, forKey: .x)
        try container.encode(y, forKey: .y)
        try container.encode(w, forKey: .w)
        try container.encode(h, forKey: .h)
        try container.encode(r, forKey: .r)
        try container.encode(rx, forKey: .rx)
        try container.encode(ry, forKey: .ry)
        try container.encode(shape, forKey: .shape)
        try container.encode(defaultCode, forKey: .defaultCode)
        try container.encodeIfPresent(hidUsage, forKey: .hidUsage)
    }

    /// Center of the key cell in layout units.
    public var center: CGPoint {
        CGPoint(x: x + w / 2, y: y + h / 2)
    }
}

public struct PresetLayer: Codable, Hashable, Sendable {
    public let name: String
    public let keys: [String: String]

    public init(name: String, keys: [String: String]) {
        self.name = name
        self.keys = keys
    }
}

public struct MatrixDimensions: Codable, Hashable, Sendable {
    public let rows: Int
    public let cols: Int

    public init(rows: Int, cols: Int) {
        self.rows = rows
        self.cols = cols
    }
}

public enum LayoutPresetID: String, Codable, CaseIterable, Sendable {
    case standardJIS = "standard_jis"
    case standardUS = "standard_us"
    case magicKeyboardJIS = "magic_keyboard_jis"
    /// Internal case name is kept for source compatibility; the physical
    /// layout has 48 keys (4 rows x 6 columns per half).
    case cornixLP42 = "cornix_lp_48"
    /// User-supplied layout loaded from a JSON file at runtime.
    case custom = "custom"

    /// Layouts shipped inside the app bundle. `.custom` is loaded at runtime
    /// and is intentionally excluded from bundled resource iteration.
    public static let bundledCases: [LayoutPresetID] = [
        .standardJIS, .standardUS, .magicKeyboardJIS, .cornixLP42
    ]

    public var displayName: String {
        switch self {
        case .standardJIS: return "標準キーボード (JIS)"
        case .standardUS: return "標準キーボード (US)"
        case .magicKeyboardJIS: return "Magic Keyboard (JIS)"
        case .cornixLP42: return "Cornix LP (48)"
        case .custom: return "カスタム JSON"
        }
    }

    public var detailName: String {
        switch self {
        case .standardJIS: return "一般的な標準 JIS キーボード"
        case .standardUS: return "一般的な標準 US キーボード"
        case .magicKeyboardJIS: return "MacBook 内蔵 Magic Keyboard (JIS)"
        case .cornixLP42: return "Cornix LP (左右分割・48キー)"
        case .custom: return "読み込んだカスタムバインディング"
        }
    }

    public var defaultLayerCount: Int {
        switch self {
        case .standardJIS, .standardUS: return 1
        case .magicKeyboardJIS: return 1
        case .cornixLP42: return 10
        case .custom: return 1
        }
    }
}

public struct KeyLayoutPreset: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let presetId: LayoutPresetID
    public let name: String
    public let description: String
    /// Optional explicit switch-matrix size. Cornix LP uses the Vial 8x7 matrix,
    /// where column 6 is reserved for the rotary encoders (not physical keys).
    public let matrix: MatrixDimensions?
    public let keys: [KeyDefinition]
    public let layers: [PresetLayer]?
    /// Optional label style for generic/custom layouts. When omitted, standard
    /// US uses US legends and every other layout uses JIS legends.
    public let labelStyle: KeyboardLabelStyle?

    public init(
        schemaVersion: Int = 1,
        presetId: LayoutPresetID,
        name: String,
        description: String,
        matrix: MatrixDimensions? = nil,
        keys: [KeyDefinition],
        layers: [PresetLayer]? = nil,
        labelStyle: KeyboardLabelStyle? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.presetId = presetId
        self.name = name
        self.description = description
        self.matrix = matrix
        self.keys = keys
        self.layers = layers
        self.labelStyle = labelStyle
    }

    public var matrixDimensions: (rows: Int, cols: Int)? {
        if let matrix {
            return (matrix.rows, matrix.cols)
        }
        let positions = keys.compactMap(\.matrix)
        guard let maxRow = positions.map(\.row).max(), let maxCol = positions.map(\.col).max() else {
            return nil
        }
        return (maxRow + 1, maxCol + 1)
    }

    public func key(id: String) -> KeyDefinition? {
        keys.first { $0.id == id }
    }

    public var effectiveLabelStyle: KeyboardLabelStyle {
        labelStyle ?? (presetId == .standardUS ? .us : .jis)
    }

    public var layerCount: Int {
        max(1, layers?.count ?? presetId.defaultLayerCount)
    }
}

public enum LayoutPresetError: Error, LocalizedError, Equatable {
    case resourceMissing(String)
    case invalidPreset(String)

    public var errorDescription: String? {
        switch self {
        case .resourceMissing(let name): return "Preset resource is missing: \(name)"
        case .invalidPreset(let reason): return "Invalid layout preset: \(reason)"
        }
    }
}

/// Loads and validates the bundled JSON layout presets.
public enum LayoutPresetStore {
    public static func loadBundled() throws -> [LayoutPresetID: KeyLayoutPreset] {
        var result: [LayoutPresetID: KeyLayoutPreset] = [:]
        for id in LayoutPresetID.bundledCases {
            result[id] = try loadBundled(id)
        }
        return result
    }

    public static func loadBundled(_ id: LayoutPresetID) throws -> KeyLayoutPreset {
        let candidates = resourceCandidates(for: id)
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw LayoutPresetError.resourceMissing(id.rawValue)
        }
        return try load(from: url)
    }

    public static func load(from url: URL) throws -> KeyLayoutPreset {
        let data = try Data(contentsOf: url)
        return try decode(data)
    }

    /// Loads a user-supplied layout JSON. Any valid preset JSON is accepted and
    /// normalized to `presetId: "custom"` so it participates in custom JSON
    /// selection/reset without overwriting bundled layouts.
    public static func loadCustom(from url: URL) throws -> KeyLayoutPreset {
        let preset = try load(from: url)
        return KeyLayoutPreset(
            schemaVersion: preset.schemaVersion,
            presetId: .custom,
            name: preset.name,
            description: preset.description,
            matrix: preset.matrix,
            keys: preset.keys,
            layers: preset.layers,
            labelStyle: preset.labelStyle
        )
    }

    public static func decode(_ data: Data) throws -> KeyLayoutPreset {
        let preset: KeyLayoutPreset
        do {
            preset = try JSONDecoder().decode(KeyLayoutPreset.self, from: data)
        } catch {
            throw LayoutPresetError.invalidPreset("JSON decode failed: \(error)")
        }
        try validate(preset)
        return preset
    }

    public static func validate(_ preset: KeyLayoutPreset) throws {
        guard preset.schemaVersion == 1 else {
            throw LayoutPresetError.invalidPreset("unsupported schemaVersion \(preset.schemaVersion)")
        }
        guard !preset.keys.isEmpty else {
            throw LayoutPresetError.invalidPreset("no keys defined")
        }
        var ids = Set<String>()
        var matrices = Set<MatrixPosition>()
        if let matrix = preset.matrix, matrix.rows <= 0 || matrix.cols <= 0 {
            throw LayoutPresetError.invalidPreset("matrix dimensions must be positive")
        }
        for key in preset.keys {
            guard ids.insert(key.id).inserted else {
                throw LayoutPresetError.invalidPreset("duplicate key id \(key.id)")
            }
            guard key.w > 0, key.h > 0 else {
                throw LayoutPresetError.invalidPreset("non-positive size for \(key.id)")
            }
            guard key.x.isFinite, key.y.isFinite, key.r.isFinite, key.rx.isFinite, key.ry.isFinite else {
                throw LayoutPresetError.invalidPreset("non-finite coordinate for \(key.id)")
            }
            guard key.rx >= 0, key.rx <= key.w, key.ry >= 0, key.ry <= key.h else {
                throw LayoutPresetError.invalidPreset("pivot outside key \(key.id)")
            }
            if let matrix = key.matrix {
                guard matrix.row >= 0, matrix.col >= 0 else {
                    throw LayoutPresetError.invalidPreset("negative matrix coordinate for \(key.id)")
                }
                if let layoutMatrix = preset.matrix,
                   matrix.row >= layoutMatrix.rows || matrix.col >= layoutMatrix.cols {
                    throw LayoutPresetError.invalidPreset("matrix coordinate for \(key.id) is outside matrix dimensions")
                }
                guard matrices.insert(matrix).inserted else {
                    throw LayoutPresetError.invalidPreset("duplicate matrix position \(matrix) for \(key.id)")
                }
            }
            guard !key.defaultCode.isEmpty else {
                throw LayoutPresetError.invalidPreset("empty defaultCode for \(key.id)")
            }
        }
        if let layers = preset.layers {
            guard !layers.isEmpty else {
                throw LayoutPresetError.invalidPreset("layers must not be empty when present")
            }
            for layer in layers {
                for keyID in layer.keys.keys where !ids.contains(keyID) {
                    throw LayoutPresetError.invalidPreset("layer \(layer.name) references unknown key \(keyID)")
                }
            }
        }
    }

    private static func resourceCandidates(for id: LayoutPresetID) -> [URL] {
        let fileName = "\(id.rawValue).json"
        var urls: [URL] = []
        if let resourceURL = Bundle.module.resourceURL {
            urls.append(resourceURL.appendingPathComponent("Presets/\(fileName)"))
            urls.append(resourceURL.appendingPathComponent(fileName))
        }
        if let mainURL = Bundle.main.resourceURL {
            urls.append(mainURL.appendingPathComponent("Presets/\(fileName)"))
            urls.append(mainURL.appendingPathComponent("KeyOverlay_KeyOverlayCore.bundle/Presets/\(fileName)"))
            urls.append(mainURL.appendingPathComponent("KeyOverlay_KeyOverlayCore.bundle/\(fileName)"))
        }
        // Running tests / unbundled executables from the package root.
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        urls.append(cwd.appendingPathComponent("Sources/KeyOverlayCore/Resources/Presets/\(fileName)"))
        return urls
    }

    /// Locates the bundled example custom layout used by previews and docs.
    public static func exampleCustomLayoutURL() -> URL? {
        let fileName = "custom_keyboard_example.json"
        var urls: [URL] = []
        if let resourceURL = Bundle.module.resourceURL {
            urls.append(resourceURL.appendingPathComponent("Examples/\(fileName)"))
            urls.append(resourceURL.appendingPathComponent(fileName))
        }
        if let mainURL = Bundle.main.resourceURL {
            urls.append(mainURL.appendingPathComponent("Examples/\(fileName)"))
            urls.append(mainURL.appendingPathComponent("KeyOverlay_KeyOverlayCore.bundle/Examples/\(fileName)"))
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        urls.append(cwd.appendingPathComponent("Sources/KeyOverlayCore/Resources/Examples/\(fileName)"))
        return urls.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// Pure layout geometry helpers shared by SwiftUI rendering and unit tests.
public struct LayoutGeometry: Sendable {
    public static let defaultUnitSize: CGFloat = 48
    /// Fraction of one unit inset on each side of a key cell. Adjacent keys therefore
    /// have a physical gap of `2 * keyInsetRatio * unitSize`.
    public static let keyInsetRatio: CGFloat = 0.045
    /// GlassEffectContainer spacing is derived from the physical gap and kept smaller
    /// so neighboring key glass effects never merge.
    public static let glassSpacingRatioOfGap: CGFloat = 0.25
    public static let canvasPaddingUnits: CGFloat = 0.12

    public let keys: [KeyDefinition]
    public let unitSize: CGFloat

    public init(keys: [KeyDefinition], unitSize: CGFloat = LayoutGeometry.defaultUnitSize) {
        self.keys = keys
        self.unitSize = unitSize
        self.keyInset = LayoutGeometry.keyInsetRatio * unitSize
    }

    public let keyInset: CGFloat

    /// Physical gap in points between two neighboring key caps.
    public var physicalKeyGap: CGFloat { keyInset * 2 }

    /// Spacing passed to `GlassEffectContainer(spacing:)`; strictly smaller than the physical gap.
    public var glassContainerSpacing: CGFloat { physicalKeyGap * LayoutGeometry.glassSpacingRatioOfGap }

    /// Unrotated key cell frame in points, including the layout origin offset.
    public func cellFramePoints(for key: KeyDefinition) -> CGRect {
        let offset = keyOriginOffsetUnits()
        return CGRect(
            x: (offset.x + CGFloat(key.x)) * unitSize,
            y: (offset.y + CGFloat(key.y)) * unitSize,
            width: CGFloat(key.w) * unitSize,
            height: CGFloat(key.h) * unitSize
        )
    }

    /// Inset key-cap frame in points. This is the frame of the `Shape` passed to `.glassEffect`.
    public func keycapFramePoints(for key: KeyDefinition) -> CGRect {
        cellFramePoints(for: key).insetBy(dx: keyInset, dy: keyInset)
    }

    /// Center used with SwiftUI `.position(x:y:)`.
    public func centerPoints(for key: KeyDefinition) -> CGPoint {
        let cell = cellFramePoints(for: key)
        return CGPoint(x: cell.midX, y: cell.midY)
    }

    /// Rotation anchor inside the keycap view. `rx`/`ry` are pivot offsets from the cell's
    /// top-left corner in layout units.
    public func rotationAnchor(for key: KeyDefinition) -> CGPoint {
        guard key.w > 0, key.h > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let anchorX = key.rx / key.w
        let anchorY = key.ry / key.h
        if anchorX == 0 && anchorY == 0 { return CGPoint(x: 0.5, y: 0.5) }
        return CGPoint(x: anchorX, y: anchorY)
    }

    public struct Bounds: Equatable, Sendable {
        public let minX: CGFloat
        public let minY: CGFloat
        public let maxX: CGFloat
        public let maxY: CGFloat

        public var width: CGFloat { maxX - minX }
        public var height: CGFloat { maxY - minY }
    }

    /// Axis-aligned bounds of all key cells after applying each key's rotation around
    /// its pivot (x + rx, y + ry), in layout units. Does not include canvas padding.
    public func contentBoundsUnits() -> Bounds {
        var bounds: Bounds?
        for key in keys {
            let cell = CGRect(x: key.x, y: key.y, width: key.w, height: key.h)
            let rotated = LayoutGeometry.rotatedBounds(of: cell, degrees: key.r, pivot: CGPoint(x: key.x + key.rx, y: key.y + key.ry))
            if let current = bounds {
                bounds = Bounds(
                    minX: min(current.minX, rotated.minX),
                    minY: min(current.minY, rotated.minY),
                    maxX: max(current.maxX, rotated.maxX),
                    maxY: max(current.maxY, rotated.maxY)
                )
            } else {
                let b = Bounds(minX: rotated.minX, minY: rotated.minY, maxX: rotated.maxX, maxY: rotated.maxY)
                bounds = b
            }
        }
        return bounds ?? Bounds(minX: 0, minY: 0, maxX: 0, maxY: 0)
    }

    /// Panel size in points including a tiny transparent padding for glass highlights.
    public func canvasSizePoints() -> CGSize {
        let bounds = contentBoundsUnits()
        return CGSize(
            width: ceil((bounds.width + LayoutGeometry.canvasPaddingUnits * 2) * unitSize),
            height: ceil((bounds.height + LayoutGeometry.canvasPaddingUnits * 2) * unitSize)
        )
    }

    /// Converts unit coordinates to points, honoring the bounding-box origin if it ever
    /// becomes negative due to rotation.
    public func keyOriginOffsetUnits() -> CGPoint {
        let bounds = contentBoundsUnits()
        return CGPoint(
            x: LayoutGeometry.canvasPaddingUnits - bounds.minX,
            y: LayoutGeometry.canvasPaddingUnits - bounds.minY
        )
    }

    public static func rotatedBounds(of rect: CGRect, degrees: Double, pivot: CGPoint) -> CGRect {
        let radians = degrees * .pi / 180
        let c = CGFloat(cos(radians))
        let s = CGFloat(sin(radians))
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY)
        ]
        let rotated = corners.map { point -> CGPoint in
            let dx = point.x - pivot.x
            let dy = point.y - pivot.y
            return CGPoint(x: pivot.x + dx * c - dy * s, y: pivot.y + dx * s + dy * c)
        }
        let xs = rotated.map(\.x)
        let ys = rotated.map(\.y)
        return CGRect(
            x: xs.min() ?? rect.minX,
            y: ys.min() ?? rect.minY,
            width: (xs.max() ?? rect.maxX) - (xs.min() ?? rect.minX),
            height: (ys.max() ?? rect.maxY) - (ys.min() ?? rect.minY)
        )
    }
}
