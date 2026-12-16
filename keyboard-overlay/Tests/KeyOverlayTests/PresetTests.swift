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
        XCTAssertEqual(Set(presets.keys), Set(LayoutPresetID.bundledCases))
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

    func testCornixLP48Has48KeysAndSplitStructure() throws {
        let cornix = try XCTUnwrap(presets[.cornixLP42])
        XCTAssertEqual(cornix.presetId, .cornixLP42)
        XCTAssertEqual(cornix.presetId.rawValue, "cornix_lp_48")
        XCTAssertTrue(cornix.name.contains("48"))
        XCTAssertEqual(cornix.keys.count, 48)
        XCTAssertEqual(Set(cornix.keys.map(\.id)).count, 48)
        XCTAssertEqual(Set(cornix.keys.compactMap(\.matrix)).count, 48)

        // 4 rows x 6 columns per hand: matrix rows 0...3 and 4...7, cols 0...5.
        let expectedMatrices = Set(
            (0..<8).flatMap { row in (0..<6).map { MatrixPosition(row: row, col: $0) } }
        )
        XCTAssertEqual(Set(cornix.keys.compactMap(\.matrix)), expectedMatrices)
        XCTAssertEqual(cornix.matrixDimensions?.rows, 8)
        XCTAssertEqual(cornix.matrixDimensions?.cols, 7)
        XCTAssertTrue(
            cornix.keys.allSatisfy { $0.matrix?.col != 6 },
            "matrix column 6 is reserved for the rotary encoders, not physical keys"
        )

        // Every hand has 4 x 6 = 24 keys, including the three extra bottom-row keys.
        let leftKeys = cornix.keys.filter { ($0.matrix?.row ?? -1) < 4 }
        let rightKeys = cornix.keys.filter { ($0.matrix?.row ?? -1) >= 4 }
        XCTAssertEqual(leftKeys.count, 24)
        XCTAssertEqual(rightKeys.count, 24)

        let bottomLeft = [MatrixPosition(row: 3, col: 0), MatrixPosition(row: 3, col: 1), MatrixPosition(row: 3, col: 2)]
        let bottomRight = [MatrixPosition(row: 7, col: 0), MatrixPosition(row: 7, col: 1), MatrixPosition(row: 7, col: 2)]
        for matrix in bottomLeft + bottomRight {
            XCTAssertTrue(cornix.keys.contains { $0.matrix == matrix }, "missing key at \(matrix)")
        }
        XCTAssertEqual(cornix.key(id: "L30")?.matrix, MatrixPosition(row: 3, col: 0))
        XCTAssertEqual(cornix.key(id: "L31")?.matrix, MatrixPosition(row: 3, col: 1))
        XCTAssertEqual(cornix.key(id: "L32")?.matrix, MatrixPosition(row: 3, col: 2))
        XCTAssertEqual(cornix.key(id: "R70")?.matrix, MatrixPosition(row: 7, col: 0))
        XCTAssertEqual(cornix.key(id: "R71")?.matrix, MatrixPosition(row: 7, col: 1))
        XCTAssertEqual(cornix.key(id: "R72")?.matrix, MatrixPosition(row: 7, col: 2))

        XCTAssertEqual(cornix.key(id: "LT0")?.matrix, MatrixPosition(row: 3, col: 3))
        XCTAssertEqual(cornix.key(id: "LT1")?.matrix, MatrixPosition(row: 3, col: 4))
        XCTAssertEqual(cornix.key(id: "LT2")?.matrix, MatrixPosition(row: 3, col: 5))
        XCTAssertEqual(cornix.key(id: "RT0")?.matrix, MatrixPosition(row: 7, col: 5))
        XCTAssertEqual(cornix.key(id: "RT1")?.matrix, MatrixPosition(row: 7, col: 4))
        XCTAssertEqual(cornix.key(id: "RT2")?.matrix, MatrixPosition(row: 7, col: 3))
    }

    func testCornixLP48ColumnStaggerBottomRowAndThumbGeometry() throws {
        let cornix = try XCTUnwrap(presets[.cornixLP42])
        let stagger = [0.375, 0.375, 0.125, 0.0, 0.125, 0.25]
        for row in 0..<3 {
            for col in 0..<6 {
                let leftKey = try XCTUnwrap(cornix.key(id: "L\(row)\(col)"))
                XCTAssertEqual(leftKey.x, 0.5 + Double(col), accuracy: 0.0001)
                XCTAssertEqual(leftKey.y, stagger[col] + Double(row), accuracy: 0.0001)
                XCTAssertEqual(leftKey.w, 1.0, accuracy: 0.0001)
                XCTAssertEqual(leftKey.h, 1.0, accuracy: 0.0001)
                XCTAssertEqual(leftKey.r, 0)

                let rightKey = try XCTUnwrap(
                    cornix.keys.first { $0.matrix == MatrixPosition(row: 4 + row, col: col) }
                )
                XCTAssertEqual(rightKey.x, 18.0 - Double(col), accuracy: 0.0001)
                XCTAssertEqual(rightKey.y, stagger[col] + Double(row), accuracy: 0.0001)
                XCTAssertEqual(rightKey.w, 1.0, accuracy: 0.0001)
                XCTAssertEqual(rightKey.h, 1.0, accuracy: 0.0001)
                XCTAssertEqual(rightKey.r, 0)
            }
        }
        // Distinct column offsets prove the columns are staggered, not a uniform grid.
        let leftColumnTops = Set((0..<6).map { col in cornix.key(id: "L0\(col)")!.y })
        XCTAssertEqual(leftColumnTops.count, 4)
        XCTAssertGreaterThan(leftColumnTops.max()! - leftColumnTops.min()!, 0.36)

        // Bottom row has six keys per hand: three staggered outer keys and three
        // thumb-cluster keys. The first thumb key is axis-aligned; the next two
        // fan at +8/+16 degrees on the left and mirror at -8/-16 on the right.
        XCTAssertEqual(cornix.key(id: "L30")?.x ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "L30")?.y ?? 0, 3.375, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "L31")?.x ?? 0, 1.5, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "L31")?.y ?? 0, 3.375, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "L32")?.x ?? 0, 2.5, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "L32")?.y ?? 0, 3.125, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "R70")?.x ?? 0, 18.0, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "R70")?.y ?? 0, 3.375, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "R71")?.x ?? 0, 17.0, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "R71")?.y ?? 0, 3.375, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "R72")?.x ?? 0, 16.0, accuracy: 0.0001)
        XCTAssertEqual(cornix.key(id: "R72")?.y ?? 0, 3.125, accuracy: 0.0001)

        let lt0 = try XCTUnwrap(cornix.key(id: "LT0"))
        let lt1 = try XCTUnwrap(cornix.key(id: "LT1"))
        let lt2 = try XCTUnwrap(cornix.key(id: "LT2"))
        let rt0 = try XCTUnwrap(cornix.key(id: "RT0"))
        let rt1 = try XCTUnwrap(cornix.key(id: "RT1"))
        let rt2 = try XCTUnwrap(cornix.key(id: "RT2"))
        XCTAssertEqual(lt0.x, 4.1667, accuracy: 0.0001)
        XCTAssertEqual(lt0.y, 3.425, accuracy: 0.0001)
        XCTAssertEqual(lt0.r, 0, accuracy: 0.0001)
        XCTAssertEqual(rt2.x, 14.3333, accuracy: 0.0001)
        XCTAssertEqual(rt2.y, 3.425, accuracy: 0.0001)
        XCTAssertEqual(rt2.r, 0, accuracy: 0.0001)
        XCTAssertEqual(lt1.r, 8, accuracy: 0.0001)
        XCTAssertEqual(lt2.r, 16, accuracy: 0.0001)
        XCTAssertEqual(rt1.r, -8, accuracy: 0.0001)
        XCTAssertEqual(rt0.r, -16, accuracy: 0.0001)
        for key in [lt1, lt2, rt0, rt1] {
            XCTAssertEqual(key.rx, 0.5, accuracy: 0.0001)
            XCTAssertEqual(key.ry, 0.5, accuracy: 0.0001)
        }

        // Final rotated centers expand the KLE r/rx/ry pivots exactly.
        let lt1Center = finalCenter(of: lt1)
        let lt2Center = finalCenter(of: lt2)
        let rt1Center = finalCenter(of: rt1)
        let rt0Center = finalCenter(of: rt0)
        XCTAssertEqual(lt1Center.x, 5.785416, accuracy: 0.0001)
        XCTAssertEqual(lt1Center.y, 3.999501, accuracy: 0.0001)
        XCTAssertEqual(lt2Center.x, 6.942199, accuracy: 0.0001)
        XCTAssertEqual(lt2Center.y, 4.069742, accuracy: 0.0001)
        XCTAssertEqual(rt1Center.x, 13.714584, accuracy: 0.0001)
        XCTAssertEqual(rt1Center.y, 3.999501, accuracy: 0.0001)
        XCTAssertEqual(rt0Center.x, 12.557801, accuracy: 0.0001)
        XCTAssertEqual(rt0Center.y, 4.069742, accuracy: 0.0001)

        // The two hands are exact mirror images across x = 9.75.
        for row in 0..<4 {
            for col in 0..<6 {
                let left = try XCTUnwrap(cornix.keys.first { $0.matrix == MatrixPosition(row: row, col: col) })
                let right = try XCTUnwrap(cornix.keys.first { $0.matrix == MatrixPosition(row: row + 4, col: col) })
                let lc = finalCenter(of: left)
                let rc = finalCenter(of: right)
                XCTAssertEqual(lc.x + rc.x, 19.5, accuracy: 0.0001, "mirror x for \(left.id)/\(right.id)")
                XCTAssertEqual(lc.y, rc.y, accuracy: 0.0001, "mirror y for \(left.id)/\(right.id)")
                XCTAssertEqual(right.r, -left.r, accuracy: 0.0001, "mirror rotation for \(left.id)/\(right.id)")
            }
        }

        // Bounds/canvas are derived from the 18.5u-wide, rotated-thumb layout.
        let geometry = LayoutGeometry(keys: cornix.keys)
        let bounds = geometry.contentBoundsUnits()
        XCTAssertEqual(bounds.minX, 0.5, accuracy: 0.0001)
        XCTAssertEqual(bounds.minY, 0.0, accuracy: 0.0001)
        XCTAssertEqual(bounds.maxX, 19.0, accuracy: 0.0001)
        XCTAssertEqual(bounds.width, 18.5, accuracy: 0.0001)
        XCTAssertEqual(bounds.height, 4.688191, accuracy: 0.0001)
        let canvas = geometry.canvasSizePoints()
        XCTAssertEqual(canvas.width, 900, accuracy: 0.001)
        XCTAssertEqual(canvas.height, 237, accuracy: 0.001)
        let originOffset = geometry.keyOriginOffsetUnits()
        XCTAssertEqual(originOffset.x, LayoutGeometry.canvasPaddingUnits - bounds.minX, accuracy: 0.0001)
        XCTAssertEqual(originOffset.y, LayoutGeometry.canvasPaddingUnits - bounds.minY, accuracy: 0.0001)
    }

    func testCornixPresetIncludesComplete10LayerVialKeymapAndResolution() throws {
        let cornix = try XCTUnwrap(presets[.cornixLP42])
        let layers = try XCTUnwrap(cornix.layers)
        XCTAssertEqual(layers.count, 10)
        XCTAssertEqual(layers.map(\.name), ["Base", "Layer 1", "Layer 2", "Layer 3", "Layer 4", "Layer 5", "Layer 6", "Layer 7", "Layer 8", "Layer 9"])
        for layer in layers {
            XCTAssertEqual(Set(layer.keys.keys), Set(cornix.keys.map(\.id)), "layer \(layer.name) must define all 48 keys")
        }
        for key in cornix.keys {
            XCTAssertEqual(layers[0].keys[key.id], key.defaultCode, "base layer/defaultCode mismatch for \(key.id)")
        }
        // The six added bottom-row keys carry the real device fallback codes.
        XCTAssertEqual(cornix.key(id: "L30")?.defaultCode, "KC_LCTL")
        XCTAssertEqual(cornix.key(id: "L31")?.defaultCode, "KC_LGUI")
        XCTAssertEqual(cornix.key(id: "L32")?.defaultCode, "KC_LALT")
        XCTAssertEqual(cornix.key(id: "R70")?.defaultCode, "KC_RGHT")
        XCTAssertEqual(cornix.key(id: "R71")?.defaultCode, "KC_DOWN")
        XCTAssertEqual(cornix.key(id: "R72")?.defaultCode, "KC_LEFT")
        XCTAssertEqual(cornix.key(id: "LT0")?.defaultCode, "KC_LSFT")
        XCTAssertEqual(cornix.key(id: "LT1")?.defaultCode, "KC_LALT")
        XCTAssertEqual(cornix.key(id: "RT0")?.defaultCode, "LT(1, KC_SPC)")
        XCTAssertEqual(cornix.key(id: "RT2")?.defaultCode, "LT(2, KC_ENT)")

        let keymap = try XCTUnwrap(VialKeymap.fromPreset(cornix))
        XCTAssertEqual(keymap.layerCount, 10)
        XCTAssertEqual(keymap.rows, 8)
        XCTAssertEqual(keymap.cols, 7)
        XCTAssertEqual(keymap.layerNames, layers.map(\.name))
        XCTAssertEqual(keymap.rawKeycode(layer: 0, position: MatrixPosition(row: 3, col: 0)), "KC_LCTL")
        XCTAssertEqual(keymap.rawKeycode(layer: 0, position: MatrixPosition(row: 7, col: 2)), "KC_LEFT")
        XCTAssertEqual(keymap.rawKeycode(layer: 0, position: MatrixPosition(row: 7, col: 5)), "LT(1, KC_SPC)")
        XCTAssertEqual(keymap.rawKeycode(layer: 1, position: MatrixPosition(row: 5, col: 5)), "KC_LEFT")
        XCTAssertEqual(keymap.rawKeycode(layer: 2, position: MatrixPosition(row: 0, col: 1)), "LSFT(KC_1)")
        // Encoder cells in matrix column 6 are never counted as physical keys.
        XCTAssertEqual(keymap.rawKeycode(layer: 0, position: MatrixPosition(row: 2, col: 6)), "KC_NO")
        XCTAssertEqual(keymap.rawKeycode(layer: 0, position: MatrixPosition(row: 5, col: 6)), "KC_NO")

        // LT(|) layer resolution and hold-source highlighting with the real keymap.
        let resolver = VialLayerResolver(keymap: keymap)
        let spaceLayer = MatrixPosition(row: 7, col: 5) // RT0 LT(1, KC_SPC)
        let symbolLayer = MatrixPosition(row: 7, col: 3) // RT2 LT(2, KC_ENT)
        XCTAssertEqual(resolver.activeLayer(heldPositions: []), 0)
        XCTAssertEqual(resolver.activeLayer(heldPositions: [spaceLayer]), 1)
        XCTAssertEqual(resolver.activeLayer(heldPositions: [symbolLayer]), 2)
        XCTAssertEqual(resolver.activeLayer(heldPositions: [spaceLayer, symbolLayer]), 2)
        XCTAssertEqual(resolver.layerHoldSourcePositions(heldPositions: [spaceLayer], activeLayer: 1), [spaceLayer])
        XCTAssertEqual(
            resolver.layerHoldSourcePositions(heldPositions: [spaceLayer, symbolLayer], activeLayer: 2),
            [spaceLayer, symbolLayer]
        )

        func presentation(keyID: String, layer: Int, shifted: Bool = false) throws -> QMKKeyPresentation {
            let key = try XCTUnwrap(cornix.key(id: keyID))
            return resolver.qmkPresentation(for: key, activeLayer: layer, shifted: shifted)
        }
        XCTAssertEqual(try presentation(keyID: "R10", layer: 1).mainLabel, "←")
        XCTAssertEqual(try presentation(keyID: "R11", layer: 1).mainLabel, "↓")
        XCTAssertEqual(try presentation(keyID: "R12", layer: 1).mainLabel, "↑")
        XCTAssertEqual(try presentation(keyID: "R13", layer: 1).mainLabel, "→")
        XCTAssertEqual(try presentation(keyID: "L01", layer: 2).mainLabel, "!")
        XCTAssertEqual(try presentation(keyID: "R02", layer: 2).mainLabel, "7")
        XCTAssertEqual(try presentation(keyID: "R10", layer: 2).mainLabel, "@")
        XCTAssertEqual(try presentation(keyID: "L00", layer: 0).mainLabel, "Esc")
    }

    func testCornixJSONHasCompleteSchemaFields() throws {
        let url = try XCTUnwrap(presetURL(id: "cornix_lp_48"))
        let raw = try Data(contentsOf: url)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        XCTAssertEqual(object["presetId"] as? String, "cornix_lp_48")
        XCTAssertEqual(object["name"] as? String, "Cornix LP (48 keys)")
        let rawKeys = try XCTUnwrap(object["keys"] as? [[String: Any]])
        XCTAssertEqual(rawKeys.count, 48)
        for rawKey in rawKeys {
            for field in ["id", "matrix", "x", "y", "w", "h", "r", "rx", "ry", "shape", "defaultCode"] {
                XCTAssertNotNil(rawKey[field], "missing field \(field) in \(rawKey["id"] ?? "?")")
            }
            let matrix = try XCTUnwrap(rawKey["matrix"] as? [Int])
            XCTAssertEqual(matrix.count, 2)
            XCTAssertTrue((0..<8).contains(matrix[0]))
            XCTAssertTrue((0..<6).contains(matrix[1]), "column 6 is encoder-only")
        }
        let rawLayers = try XCTUnwrap(object["layers"] as? [[String: Any]])
        XCTAssertEqual(rawLayers.count, 10)
        for layer in rawLayers {
            let keys = try XCTUnwrap(layer["keys"] as? [String: String])
            XCTAssertEqual(keys.count, 48)
        }
    }

    private func finalCenter(of key: KeyDefinition) -> CGPoint {
        let cell = CGRect(x: key.x, y: key.y, width: key.w, height: key.h)
        let bounds = LayoutGeometry.rotatedBounds(
            of: cell,
            degrees: key.r,
            pivot: CGPoint(x: key.x + key.rx, y: key.y + key.ry)
        )
        return CGPoint(x: bounds.midX, y: bounds.midY)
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
