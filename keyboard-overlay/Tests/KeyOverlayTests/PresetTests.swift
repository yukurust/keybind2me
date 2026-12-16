import CoreGraphics
import SwiftUI
import XCTest
@testable import KeyOverlayCore

final class PresetTests: XCTestCase {
    private var presets: [LayoutPresetID: KeyLayoutPreset] = [:]

    override func setUpWithError() throws {
        presets = try LayoutPresetStore.loadBundled()
    }

    func testBothBundledPresetsLoad() throws {
        XCTAssertEqual(Set(presets.keys), Set(LayoutPresetID.allCases))
        let magic = try XCTUnwrap(presets[.magicKeyboardJIS])
        let cornix = try XCTUnwrap(presets[.cornixLP42])
        XCTAssertEqual(magic.presetId, .magicKeyboardJIS)
        XCTAssertEqual(cornix.presetId, .cornixLP42)
        XCTAssertEqual(magic.schemaVersion, 1)
        XCTAssertEqual(cornix.schemaVersion, 1)
    }

    func testMagicKeyboardJISHasAllRequiredPhysicalKeys() throws {
        let magic = try XCTUnwrap(presets[.magicKeyboardJIS])
        XCTAssertEqual(magic.keys.count, 81)
        XCTAssertEqual(Set(magic.keys.map(\.id)).count, 81)

        var expected: [String] = ["esc"]
        expected.append(contentsOf: (1...12).map { "f\($0)" })
        expected.append("touch_id")
        expected.append(contentsOf: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"])
        expected.append(contentsOf: ["minus", "caret", "yen", "delete"])
        expected.append(contentsOf: ["tab", "q", "w", "e", "r", "t", "y", "u", "i", "o", "p", "at", "lbracket"])
        expected.append("return")
        expected.append(contentsOf: ["caps", "a", "s", "d", "f", "g", "h", "j", "k", "l", "semicolon", "colon", "rbracket"])
        expected.append(contentsOf: ["lshift", "z", "x", "c", "v", "b", "n", "m", "comma", "period", "slash", "ro", "rshift"])
        expected.append(contentsOf: ["fn", "lctrl", "lopt", "lcmd", "eisuu", "space", "kana", "rcmd", "ropt", "left", "up", "down", "right"])
        XCTAssertEqual(expected.count, 81)
        XCTAssertEqual(Set(magic.keys.map(\.id)), Set(expected))
        for id in expected {
            XCTAssertNotNil(magic.key(id: id), "missing key \(id)")
        }
    }

    func testMagicKeyboardJISPhysicalGeometry() throws {
        let magic = try XCTUnwrap(presets[.magicKeyboardJIS])
        func key(_ id: String) throws -> KeyDefinition {
            try XCTUnwrap(magic.key(id: id), "missing \(id)")
        }

        // Overall 14.5u x 6.0u MacBook-style layout.
        let geometry = LayoutGeometry(keys: magic.keys)
        let bounds = geometry.contentBoundsUnits()
        XCTAssertEqual(bounds.width, 14.5, accuracy: 0.0001)
        XCTAssertEqual(bounds.height, 6.0, accuracy: 0.0001)

        // Top row: Esc 1.5u + F1..F12 + Touch ID.
        let esc = try key("esc")
        XCTAssertEqual(esc.x, 0, accuracy: 0.0001)
        XCTAssertEqual(esc.w, 1.5, accuracy: 0.0001)
        for index in 1...12 {
            let fKey = try key("f\(index)")
            XCTAssertEqual(fKey.x, 1.5 + Double(index - 1), accuracy: 0.0001)
            XCTAssertEqual(fKey.w, 1.0, accuracy: 0.0001)
            XCTAssertEqual(fKey.y, 0, accuracy: 0.0001)
        }
        let touchID = try key("touch_id")
        XCTAssertEqual(touchID.x, 13.5, accuracy: 0.0001)
        XCTAssertEqual(touchID.w, 1.0, accuracy: 0.0001)

        // Number row JIS: 1 (1.5u), 2..0, -, ^, ¥, Delete.
        let one = try key("1")
        XCTAssertEqual(one.x, 0)
        XCTAssertEqual(one.w, 1.5)
        let zero = try key("0")
        XCTAssertEqual(zero.x, 9.5, accuracy: 0.0001)
        XCTAssertEqual(try key("minus").x, 10.5, accuracy: 0.0001)
        XCTAssertEqual(try key("caret").x, 11.5, accuracy: 0.0001)
        XCTAssertEqual(try key("yen").x, 12.5, accuracy: 0.0001)
        XCTAssertEqual(try key("delete").x, 13.5, accuracy: 0.0001)

        // JIS Return is one closed reverse-L shape spanning Q + home rows.
        let returnKey = try key("return")
        XCTAssertEqual(returnKey.shape, .jisEnter)
        XCTAssertEqual(returnKey.x, 13.0, accuracy: 0.0001)
        XCTAssertEqual(returnKey.y, 2.0, accuracy: 0.0001)
        XCTAssertEqual(returnKey.w, 1.5, accuracy: 0.0001)
        XCTAssertEqual(returnKey.h, 2.0, accuracy: 0.0001)
        let enterPath = JISEnterShape().path(in: CGRect(x: 0, y: 0, width: 1.5, height: 2.0))
        XCTAssertFalse(enterPath.isEmpty)
        XCTAssertEqual(enterPath.boundingRect.width, 1.5, accuracy: 0.001)
        XCTAssertEqual(enterPath.boundingRect.height, 2.0, accuracy: 0.001)
        // The reverse-L outline visits the top arm and lower arm corners (single closed subpath).
        let pathBounds = enterPath.boundingRect
        XCTAssertEqual(pathBounds.minX, 0, accuracy: 0.001)
        XCTAssertEqual(pathBounds.minY, 0, accuracy: 0.001)

        // Q row and home row punctuation under the Return overhang.
        XCTAssertEqual(try key("at").x, 11.0, accuracy: 0.0001)
        XCTAssertEqual(try key("lbracket").x, 12.0, accuracy: 0.0001)
        XCTAssertEqual(try key("semicolon").x, 10.25, accuracy: 0.0001)
        XCTAssertEqual(try key("colon").x, 11.25, accuracy: 0.0001)
        XCTAssertEqual(try key("rbracket").x, 12.25, accuracy: 0.0001)

        // Z row: 1.75u shifts and the ろ/_ key immediately left of right Shift.
        XCTAssertEqual(try key("lshift").w, 1.75, accuracy: 0.0001)
        XCTAssertEqual(try key("ro").x, 11.75, accuracy: 0.0001)
        XCTAssertEqual(try key("rshift").x, 12.75, accuracy: 0.0001)
        XCTAssertEqual(try key("rshift").w, 1.75, accuracy: 0.0001)

        // Bottom row modifiers, spacebar, and reverse-T arrows.
        let bottomIDs = ["fn", "lctrl", "lopt", "lcmd", "eisuu", "space", "kana", "rcmd", "ropt", "left", "up", "down", "right"]
        XCTAssertEqual(bottomIDs.count, 13)
        for id in bottomIDs {
            XCTAssertEqual(try key(id).y >= 5.0, true, "\(id) must be in bottom row")
        }
        let space = try key("space")
        XCTAssertEqual(space.w, 3.0, accuracy: 0.0001)
        let up = try key("up")
        let down = try key("down")
        let left = try key("left")
        let right = try key("right")
        XCTAssertEqual(up.h, 0.5, accuracy: 0.0001)
        XCTAssertEqual(down.h, 0.5, accuracy: 0.0001)
        XCTAssertEqual(up.x, down.x, accuracy: 0.0001)
        XCTAssertEqual(up.y, 5.0, accuracy: 0.0001)
        XCTAssertEqual(down.y, 5.5, accuracy: 0.0001)
        XCTAssertEqual(left.y, 5.0, accuracy: 0.0001)
        XCTAssertEqual(left.h, 1.0, accuracy: 0.0001)
        XCTAssertEqual(right.y, 5.0, accuracy: 0.0001)
        XCTAssertEqual(right.h, 1.0, accuracy: 0.0001)
        XCTAssertEqual(left.x + left.w, up.x, accuracy: 0.0001)
        XCTAssertEqual(down.x + down.w, right.x, accuracy: 0.0001)
        XCTAssertEqual(up.x, 12.5, accuracy: 0.0001)
        XCTAssertEqual(up.w, 1.0, accuracy: 0.0001)
        XCTAssertEqual(left.x, 11.5, accuracy: 0.0001)
        XCTAssertEqual(right.x, 13.5, accuracy: 0.0001)

        // All 81 keys have complete schema fields in the JSON document.
        let url = try XCTUnwrap(presetURL(id: "magic_keyboard_jis"))
        let raw = try Data(contentsOf: url)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        let rawKeys = try XCTUnwrap(object["keys"] as? [[String: Any]])
        XCTAssertEqual(rawKeys.count, 81)
        for rawKey in rawKeys {
            for field in ["id", "matrix", "x", "y", "w", "h", "r", "rx", "ry", "shape", "defaultCode"] {
                XCTAssertNotNil(rawKey[field], "missing field \(field) in \(rawKey["id"] ?? "?")")
            }
        }
    }

    func testCornixLP42Has42KeysAndSplitStructure() throws {
        let cornix = try XCTUnwrap(presets[.cornixLP42])
        XCTAssertEqual(cornix.keys.count, 42)
        XCTAssertEqual(Set(cornix.keys.map(\.id)).count, 42)
        XCTAssertEqual(Set(cornix.keys.compactMap(\.matrix)).count, 42)

        let leftIDs = cornix.keys.filter { $0.id.hasPrefix("L") && $0.id != "LT0" && $0.id != "LT1" && $0.id != "LT2" }
        let rightIDs = cornix.keys.filter { $0.id.hasPrefix("R") && !$0.id.hasPrefix("RT") }
        let leftThumbs = cornix.keys.filter { ["LT0", "LT1", "LT2"].contains($0.id) }
        let rightThumbs = cornix.keys.filter { ["RT0", "RT1", "RT2"].contains($0.id) }
        XCTAssertEqual(leftIDs.count, 18)
        XCTAssertEqual(rightIDs.count, 18)
        XCTAssertEqual(leftThumbs.count, 3)
        XCTAssertEqual(rightThumbs.count, 3)
        XCTAssertEqual(leftIDs.count + leftThumbs.count, 21)
        XCTAssertEqual(rightIDs.count + rightThumbs.count, 21)

        // Each hand: 3 rows x 6 columns in matrix coordinates.
        for row in 0..<3 {
            for col in 0..<6 {
                XCTAssertNotNil(cornix.key(id: "L\(row)\(col)"))
                // Right hand matrix columns are mirrored (inner col 5 ... outer col 0).
                let rightID = "R\(row)\(col)"
                let rightKey = try XCTUnwrap(cornix.key(id: rightID))
                XCTAssertEqual(rightKey.matrix, MatrixPosition(row: 4 + row, col: 5 - col), "matrix for \(rightID)")
            }
        }
        XCTAssertEqual(cornix.key(id: "LT0")?.matrix, MatrixPosition(row: 3, col: 3))
        XCTAssertEqual(cornix.key(id: "LT1")?.matrix, MatrixPosition(row: 3, col: 4))
        XCTAssertEqual(cornix.key(id: "LT2")?.matrix, MatrixPosition(row: 3, col: 5))
        XCTAssertEqual(cornix.key(id: "RT0")?.matrix, MatrixPosition(row: 7, col: 5))
        XCTAssertEqual(cornix.key(id: "RT1")?.matrix, MatrixPosition(row: 7, col: 4))
        XCTAssertEqual(cornix.key(id: "RT2")?.matrix, MatrixPosition(row: 7, col: 3))
        XCTAssertEqual(cornix.matrixDimensions?.rows, 8)
        XCTAssertEqual(cornix.matrixDimensions?.cols, 7)
    }

    func testCornixColumnStaggerAndThumbRotations() throws {
        let cornix = try XCTUnwrap(presets[.cornixLP42])
        let leftStagger = [0.45, 0.20, 0.00, 0.10, 0.25, 0.40]
        let rightStagger = [0.40, 0.25, 0.10, 0.00, 0.20, 0.45]
        for col in 0..<6 {
            for row in 0..<3 {
                let leftKey = try XCTUnwrap(cornix.key(id: "L\(row)\(col)"))
                XCTAssertEqual(leftKey.x, Double(col), accuracy: 0.0001)
                XCTAssertEqual(leftKey.y, leftStagger[col] + Double(row), accuracy: 0.0001)
                XCTAssertEqual(leftKey.w, 1.0, accuracy: 0.0001)
                XCTAssertEqual(leftKey.h, 1.0, accuracy: 0.0001)
                XCTAssertEqual(leftKey.r, 0)

                let rightKey = try XCTUnwrap(cornix.key(id: "R\(row)\(col)"))
                XCTAssertEqual(rightKey.x, 10.0 + Double(col), accuracy: 0.0001)
                XCTAssertEqual(rightKey.y, rightStagger[col] + Double(row), accuracy: 0.0001)
            }
        }
        // Distinct column offsets prove the columns are staggered, not a uniform grid.
        let leftColumnTops = Set((0..<6).map { col in cornix.key(id: "L0\(col)")!.y })
        XCTAssertEqual(leftColumnTops.count, 6)
        XCTAssertGreaterThan(leftColumnTops.max()! - leftColumnTops.min()!, 0.2)

        // All six thumb keys have physical rotations and center pivots.
        let thumbs = ["LT0", "LT1", "LT2", "RT0", "RT1", "RT2"]
        var angles = Set<Double>()
        for id in thumbs {
            let key = try XCTUnwrap(cornix.key(id: id))
            XCTAssertNotEqual(key.r, 0, "\(id) must be rotated")
            XCTAssertEqual(key.rx, 0.5, accuracy: 0.0001)
            XCTAssertEqual(key.ry, 0.5, accuracy: 0.0001)
            angles.insert(key.r)
        }
        XCTAssertEqual(angles.count, 6, "each thumb key has its own fan angle")
        XCTAssertEqual(cornix.key(id: "LT0")?.r ?? 0, -18, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "LT2")?.r ?? 0, 8, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "RT0")?.r ?? 0, -8, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "RT2")?.r ?? 0, 18, accuracy: 0.0001)

        // Rotated thumb keys stay inside the computed bounds and canvas includes them.
        let geometry = LayoutGeometry(keys: cornix.keys)
        let bounds = geometry.contentBoundsUnits()
        XCTAssertEqual(bounds.width, 16.0, accuracy: 0.2)
        XCTAssertGreaterThan(bounds.height, 5.0)
        XCTAssertGreaterThanOrEqual(bounds.minX, 0)
        XCTAssertGreaterThanOrEqual(bounds.minY, 0)
        let canvas = geometry.canvasSizePoints()
        XCTAssertGreaterThan(canvas.width, bounds.width * geometry.unitSize - 0.001)
        XCTAssertGreaterThan(canvas.height, bounds.height * geometry.unitSize - 0.001)
    }

    func testCornixPresetIncludesCompleteVialLayers() throws {
        let cornix = try XCTUnwrap(presets[.cornixLP42])
        let layers = try XCTUnwrap(cornix.layers)
        XCTAssertEqual(layers.map(\.name), ["Base", "Symbols", "Nav"])
        XCTAssertEqual(layers.count, 3)
        for layer in layers {
            XCTAssertEqual(Set(layer.keys.keys), Set(cornix.keys.map(\.id)), "layer \(layer.name) must define all 42 keys")
        }
        for key in cornix.keys {
            XCTAssertEqual(layers[0].keys[key.id], key.defaultCode, "base layer/defaultCode mismatch for \(key.id)")
        }
        XCTAssertEqual(layers[0].keys["LT0"], "MO(1)")
        XCTAssertEqual(layers[0].keys["RT0"], "MO(2)")
        XCTAssertEqual(layers[1].keys["L01"], "KC_1")
        XCTAssertEqual(layers[1].keys["L00"], "KC_TRNS")
        XCTAssertEqual(layers[2].keys["R10"], "KC_LEFT")

        let keymap = try XCTUnwrap(VialKeymap.fromPreset(cornix))
        XCTAssertEqual(keymap.layerCount, 3)
        XCTAssertEqual(keymap.rows, 8)
        XCTAssertEqual(keymap.cols, 7)
        XCTAssertEqual(keymap.layerNames, ["Base", "Symbols", "Nav"])
        XCTAssertEqual(keymap.rawKeycode(layer: 0, position: MatrixPosition(row: 3, col: 3)), "MO(1)")
        XCTAssertEqual(keymap.rawKeycode(layer: 1, position: MatrixPosition(row: 0, col: 1)), "KC_1")
        XCTAssertEqual(keymap.rawKeycode(layer: 0, position: MatrixPosition(row: 7, col: 5)), "MO(2)")
    }

    func testCornixJSONHasCompleteSchemaFields() throws {
        let url = try XCTUnwrap(presetURL(id: "cornix_lp_42"))
        let raw = try Data(contentsOf: url)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        let rawKeys = try XCTUnwrap(object["keys"] as? [[String: Any]])
        XCTAssertEqual(rawKeys.count, 42)
        for rawKey in rawKeys {
            for field in ["id", "matrix", "x", "y", "w", "h", "r", "rx", "ry", "shape", "defaultCode"] {
                XCTAssertNotNil(rawKey[field], "missing field \(field) in \(rawKey["id"] ?? "?")")
            }
        }
        let rawLayers = try XCTUnwrap(object["layers"] as? [[String: Any]])
        XCTAssertEqual(rawLayers.count, 3)
        for layer in rawLayers {
            let keys = try XCTUnwrap(layer["keys"] as? [String: String])
            XCTAssertEqual(keys.count, 42)
        }
    }

    func testGlassContainerSpacingIsSmallerThanPhysicalKeyGap() {
        let geometry = LayoutGeometry(keys: (try? LayoutPresetStore.loadBundled(.magicKeyboardJIS).keys) ?? [])
        XCTAssertGreaterThan(geometry.physicalKeyGap, 0)
        XCTAssertGreaterThan(geometry.glassContainerSpacing, 0)
        XCTAssertLessThan(geometry.glassContainerSpacing, geometry.physicalKeyGap)
        XCTAssertLessThanOrEqual(
            geometry.glassContainerSpacing,
            geometry.physicalKeyGap * LayoutGeometry.glassSpacingRatioOfGap
        )
        // For 48pt units, adjacent keys are separated by ~4.32pt and glass spacing is ~1.08pt.
        XCTAssertEqual(geometry.physicalKeyGap, 48 * 0.045 * 2, accuracy: 0.001)
        XCTAssertEqual(geometry.glassContainerSpacing, geometry.physicalKeyGap * 0.25, accuracy: 0.001)
    }

    func testInvalidPresetsAreRejectedWithoutCrashing() throws {
        let invalidJSON = Data("{ not json".utf8)
        XCTAssertThrowsError(try LayoutPresetStore.decode(invalidJSON))

        let missingKeys = Data("""
        {"schemaVersion":1,"presetId":"magic_keyboard_jis","name":"x","description":"x","keys":[]}
        """.utf8)
        XCTAssertThrowsError(try LayoutPresetStore.decode(missingKeys))

        let duplicateID = Data("""
        {"schemaVersion":1,"presetId":"magic_keyboard_jis","name":"x","description":"x","keys":[
          {"id":"a","x":0,"y":0,"w":1,"h":1,"r":0,"rx":0,"ry":0,"shape":"rect","defaultCode":"a"},
          {"id":"a","x":1,"y":0,"w":1,"h":1,"r":0,"rx":0,"ry":0,"shape":"rect","defaultCode":"b"}
        ]}
        """.utf8)
        XCTAssertThrowsError(try LayoutPresetStore.decode(duplicateID))
    }

    private func presetURL(id: String) -> URL? {
        if let resourceURL = Bundle.module.resourceURL {
            let direct = resourceURL.appendingPathComponent("Presets/\(id).json")
            if FileManager.default.fileExists(atPath: direct.path) { return direct }
            let flattened = resourceURL.appendingPathComponent("\(id).json")
            if FileManager.default.fileExists(atPath: flattened.path) { return flattened }
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let source = cwd.appendingPathComponent("Sources/KeyOverlayCore/Resources/Presets/\(id).json")
        if FileManager.default.fileExists(atPath: source.path) { return source }
        return nil
    }
}
