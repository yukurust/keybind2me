import XCTest
@testable import KeyOverlayCore

final class KarabinerTests: XCTestCase {
    private let fixtureJSON = """
    {
      "profiles": [
        {
          "name": "Unused profile",
          "selected": false,
          "simple_modifications": [
            { "from": { "key_code": "a" }, "to": [ { "key_code": "x" } ] }
          ],
          "complex_modifications": { "rules": [] },
          "devices": []
        },
        {
          "name": "Work",
          "selected": true,
          "simple_modifications": [
            { "from": { "key_code": "a" }, "to": [ { "key_code": "b" } ] },
            { "from": { "key_code": "caps_lock" }, "to": [ { "key_code": "escape" } ] },
            { "from": { "key_code": "q" }, "to": [ { "key_code": "1", "modifiers": ["left_shift"] } ] }
          ],
          "complex_modifications": {
            "rules": [
              {
                "description": "Layer 1",
                "manipulators": [
                  {
                    "type": "basic",
                    "from": { "key_code": "y", "modifiers": { "optional": ["any"] } },
                    "to": [ { "key_code": "8", "modifiers": ["left_shift"] } ],
                    "conditions": [
                      { "type": "device_if", "identifiers": [ { "is_built_in_keyboard": true } ] },
                      { "type": "variable_if", "name": "cornix_layer", "value": 1 }
                    ],
                    "parameters": { "basic.to_if_alone_timeout_milliseconds": 250 }
                  },
                  {
                    "type": "basic",
                    "from": { "key_code": "u", "modifiers": { "optional": ["any"] } },
                    "to": [ { "key_code": "slash" } ],
                    "conditions": [
                      { "type": "device_if", "identifiers": [ { "is_built_in_keyboard": true } ] },
                      { "type": "variable_if", "name": "cornix_layer", "value": 1 }
                    ]
                  },
                  {
                    "type": "basic",
                    "from": { "key_code": "h", "modifiers": { "optional": ["any"] } },
                    "to": [ { "key_code": "left_arrow" } ],
                    "conditions": [
                      { "type": "variable_if", "name": "cornix_layer", "value": 2 }
                    ]
                  },
                  {
                    "type": "basic",
                    "from": { "key_code": "z", "modifiers": { "optional": ["any"] } },
                    "to": [ { "key_code": "a" } ],
                    "conditions": [
                      { "type": "device_if", "identifiers": [ { "vendor_id": 19531, "product_id": 17987 } ] }
                    ]
                  },
                  {
                    "type": "basic",
                    "from": { "key_code": "j", "modifiers": { "optional": ["any"] } },
                    "to": [ { "key_code": "2" } ],
                    "conditions": [
                      { "type": "variable_unless", "name": "blocked", "value": 1 }
                    ]
                  },
                  {
                    "type": "basic",
                    "from": { "key_code": "k" },
                    "to": [ { "set_variable": { "name": "blocked", "value": 1 } } ],
                    "to_if_alone": [ { "key_code": "k" } ],
                    "to_after_key_up": [ { "set_variable": { "name": "blocked", "value": 0 } } ]
                  },
                  {
                    "type": "basic",
                    "from": { "key_code": "n", "modifiers": { "optional": ["any"] } },
                    "to": [ { "key_code": "l" } ],
                    "conditions": [
                      { "type": "frontmost_application_if", "bundle_identifiers": ["com.example.app"] }
                    ]
                  },
                  {
                    "type": "basic",
                    "from": { "simultaneous": [ { "key_code": "d" }, { "key_code": "f" } ] },
                    "to": [ { "key_code": "japanese_eisuu" } ]
                  }
                ]
              },
              {
                "description": "Hold layers and Mod-Tap",
                "manipulators": [
                  {
                    "type": "basic",
                    "from": { "key_code": "spacebar", "modifiers": { "optional": ["any"] } },
                    "to": [ { "set_variable": { "name": "cornix_layer", "value": 2 } } ],
                    "to_if_alone": [ { "key_code": "spacebar" } ],
                    "to_after_key_up": [ { "set_variable": { "name": "cornix_layer", "value": 0 } } ],
                    "conditions": [
                      { "type": "device_if", "identifiers": [ { "is_built_in_keyboard": true } ] }
                    ],
                    "parameters": { "basic.to_if_alone_timeout_milliseconds": 250 }
                  },
                  {
                    "type": "basic",
                    "from": { "key_code": "right_command", "modifiers": { "optional": ["any"] } },
                    "to": [ { "set_variable": { "name": "cornix_layer", "value": 1 } } ],
                    "to_if_alone": [ { "key_code": "return_or_enter" } ],
                    "to_after_key_up": [ { "set_variable": { "name": "cornix_layer", "value": 0 } } ],
                    "conditions": [
                      { "type": "device_if", "identifiers": [ { "is_built_in_keyboard": true } ] }
                    ]
                  },
                  {
                    "type": "basic",
                    "from": { "key_code": "left_control", "modifiers": { "optional": ["any"] } },
                    "to": [ { "key_code": "left_control" } ],
                    "to_if_alone": [ { "key_code": "tab" } ],
                    "conditions": [
                      { "type": "device_if", "identifiers": [ { "is_built_in_keyboard": true } ] }
                    ],
                    "parameters": { "basic.to_if_alone_timeout_milliseconds": 250 }
                  },
                  {
                    "type": "basic",
                    "from": { "key_code": "f13" },
                    "to": [ { "set_variable": { "name": "nav_layer", "value": 1, "key_up_value": 0 } } ],
                    "to_if_alone": [ { "key_code": "f13" } ]
                  },
                  {
                    "type": "basic",
                    "from": { "key_code": "f15" },
                    "to": [],
                    "to_if_alone": [ { "key_code": "f15" } ],
                    "to_if_held_down": [ { "set_variable": { "name": "shift_layer", "value": 5 } } ],
                    "to_after_key_up": [ { "set_variable": { "name": "shift_layer", "value": 0 } } ]
                  },
                  {
                    "type": "basic",
                    "from": { "key_code": "x", "modifiers": { "optional": ["any"] } },
                    "to": [ { "set_variable": { "name": "plain_var", "value": 1 } } ],
                    "to_if_alone": [ { "key_code": "x" } ],
                    "to_after_key_up": [ { "set_variable": { "name": "plain_var", "value": 0 } } ]
                  },
                  {
                    "type": "basic",
                    "from": { "key_code": "v", "modifiers": { "optional": ["any"] } },
                    "to": [ { "key_code": "v" } ],
                    "to_if_alone": [ { "set_variable": { "name": "tap_layer", "value": 3 } } ]
                  }
                ]
              }
            ]
          },
          "devices": [
            {
              "identifiers": { "is_built_in_keyboard": true, "is_keyboard": true },
              "simple_modifications": [
                { "from": { "key_code": "japanese_eisuu" }, "to": [ { "key_code": "left_command" } ] }
              ]
            },
            {
              "identifiers": { "vendor_id": 19531, "product_id": 17987, "is_keyboard": true },
              "simple_modifications": [
                { "from": { "key_code": "q" }, "to": [ { "key_code": "w" } ] }
              ]
            }
          ],
          "fn_function_keys": [
            { "from": { "key_code": "f1" }, "to": [ { "consumer_key_code": "display_brightness_decrement" } ] }
          ]
        }
      ]
    }
    """

    private func parseFixture() throws -> KarabinerConfig {
        try KarabinerParser.parse(data: Data(fixtureJSON.utf8))
    }

    private func makeResolver() throws -> KarabinerResolver {
        KarabinerResolver(config: try parseFixture())
    }

    private let magic = HIDDeviceInfo.builtInMagicKeyboard
    private let cornix = HIDDeviceInfo.cornixLP

    func testParserSelectsProfileAndParsesAllStructures() throws {
        let config = try parseFixture()
        XCTAssertEqual(config.profiles.count, 2)
        let profile = try XCTUnwrap(config.selectedProfile)
        XCTAssertEqual(profile.name, "Work")
        XCTAssertTrue(profile.selected)
        XCTAssertEqual(profile.simpleModifications.count, 3)
        XCTAssertEqual(profile.deviceRules.count, 2)
        XCTAssertEqual(profile.fnFunctionKeys.count, 1)
        XCTAssertEqual(profile.fnFunctionKeys.first?.toConsumerKeyCode, "display_brightness_decrement")
        XCTAssertEqual(profile.complexRules.map(\.description), ["Layer 1", "Hold layers and Mod-Tap"])
        XCTAssertEqual(profile.complexRules[0].manipulators.count, 8)
        XCTAssertEqual(profile.complexRules[1].manipulators.count, 7)
        XCTAssertEqual(profile.simpleModifications[0].fromKeyCode, "a")
        XCTAssertEqual(profile.simpleModifications[0].toKeyCode, "b")
        XCTAssertEqual(profile.simpleModifications[2].toKeyCode, "1")
        XCTAssertEqual(profile.simpleModifications[2].toModifiers, ["left_shift"])

        let y = profile.complexRules[0].manipulators[0]
        XCTAssertEqual(y.type, "basic")
        XCTAssertEqual(y.fromKeyCode, "y")
        XCTAssertEqual(y.fromModifiers?.optional, ["any"])
        XCTAssertEqual(y.to.count, 1)
        XCTAssertEqual(y.to[0].keyCode, "8")
        XCTAssertEqual(y.to[0].modifiers, ["left_shift"])
        XCTAssertEqual(y.parameters["basic.to_if_alone_timeout_milliseconds"], 250)
        XCTAssertEqual(y.conditions.count, 2)
        XCTAssertEqual(y.conditions[0], .deviceIf(identifiers: [KarabinerDeviceIdentifiers(isBuiltInKeyboard: true)]))
        XCTAssertEqual(y.conditions[1], .variableIf(name: "cornix_layer", value: 1))

        let space = profile.complexRules[1].manipulators[0]
        XCTAssertEqual(space.toIfAlone?.first?.keyCode, "spacebar")
        XCTAssertEqual(space.toAfterKeyUp?.first?.setVariable, KarabinerVariableAssignment(name: "cornix_layer", value: 0))
        XCTAssertEqual(space.holdLayerAssignments, [KarabinerVariableAssignment(name: "cornix_layer", value: 2)])

        let f13 = profile.complexRules[1].manipulators[3]
        XCTAssertEqual(f13.to.first?.setVariable?.keyUpValue, 0)

        let simultaneous = profile.complexRules[0].manipulators[7]
        XCTAssertNil(simultaneous.fromKeyCode)
        XCTAssertTrue(simultaneous.fromHasSimultaneous)

        let n = profile.complexRules[0].manipulators[6]
        XCTAssertEqual(n.conditions, [.unsupported(type: "frontmost_application_if")])

        let f15 = profile.complexRules[1].manipulators[4]
        XCTAssertEqual(f15.holdLayerAssignments.first?.name, "shift_layer")
        XCTAssertEqual(f15.holdLayerAssignments.first?.value, 5)

        let v = profile.complexRules[1].manipulators[6]
        XCTAssertTrue(v.holdLayerAssignments.isEmpty, "tap-only set_variable must not create a hold badge")
    }

    func testParserErrorsAndEmptyConfig() {
        XCTAssertThrowsError(try KarabinerParser.parse(data: Data("not json".utf8)))
        XCTAssertThrowsError(try KarabinerParser.parse(json: [:] as [String: Any]))
        XCTAssertThrowsError(try KarabinerParser.parse(json: ["profiles": "wrong"] as [String: Any]))
        let empty = KarabinerConfig.empty
        XCTAssertNil(empty.selectedProfile)
        let resolver = KarabinerResolver(config: empty)
        let result = resolver.resolve(
            inputKeyCode: "open_bracket",
            device: magic,
            physicalModifiers: [],
            variables: KarabinerVariableState()
        )
        XCTAssertEqual(result.mainLabel, "@")
    }

    func testSimpleModificationsAndDeviceSpecificPrecedence() throws {
        let resolver = try makeResolver()
        let empty = KarabinerVariableState()

        // Profile-level simple_modifications
        let a = resolver.resolve(inputKeyCode: "a", device: magic, physicalModifiers: [], variables: empty)
        XCTAssertTrue(a.usedSimpleModification)
        XCTAssertEqual(a.outputKeyCode, "b")
        XCTAssertEqual(a.mainLabel, "B")
        XCTAssertNil(a.matchedManipulator)

        // Physical Shift passes through a simple remap without explicit to.modifiers.
        let aShift = resolver.resolve(
            inputKeyCode: "a", device: magic, physicalModifiers: ["left_shift"], variables: empty
        )
        XCTAssertEqual(aShift.outputKeyCode, "b")
        XCTAssertTrue(aShift.isShifted)
        XCTAssertEqual(aShift.mainLabel, "B")

        let caps = resolver.resolve(inputKeyCode: "caps_lock", device: magic, physicalModifiers: [], variables: empty)
        XCTAssertEqual(caps.mainLabel, "Esc")
        XCTAssertEqual(caps.outputKeyCode, "escape")

        // Explicit Shift in to.modifiers produces the JIS shifted character for 1 → !.
        let qOnMagic = resolver.resolve(inputKeyCode: "q", device: magic, physicalModifiers: [], variables: empty)
        XCTAssertEqual(qOnMagic.outputKeyCode, "1")
        XCTAssertEqual(qOnMagic.outputModifiers, ["left_shift"])
        XCTAssertEqual(qOnMagic.mainLabel, "!")

        // Device-specific simple_modifications win over profile-level for that device.
        let qOnCornix = resolver.resolve(inputKeyCode: "q", device: cornix, physicalModifiers: [], variables: empty)
        XCTAssertTrue(qOnCornix.usedSimpleModification)
        XCTAssertEqual(qOnCornix.outputKeyCode, "w")
        XCTAssertEqual(qOnCornix.mainLabel, "W")

        // Built-in-only device rule applies to Magic, not to Cornix.
        let eisuuOnMagic = resolver.resolve(
            inputKeyCode: "japanese_eisuu", device: magic, physicalModifiers: [], variables: empty
        )
        XCTAssertTrue(eisuuOnMagic.usedSimpleModification)
        XCTAssertEqual(eisuuOnMagic.outputKeyCode, "left_command")
        XCTAssertEqual(eisuuOnMagic.mainLabel, "⌘")
        let eisuuOnCornix = resolver.resolve(
            inputKeyCode: "japanese_eisuu", device: cornix, physicalModifiers: [], variables: empty
        )
        XCTAssertFalse(eisuuOnCornix.usedSimpleModification)
        XCTAssertEqual(eisuuOnCornix.mainLabel, "英数")
    }

    func testSimpleThenComplexPipelineOrder() {
        let simple = KarabinerSimpleModification(fromKeyCode: "a", toKeyCode: "b")
        let manipulator = KarabinerManipulator(
            fromKeyCode: "b",
            fromModifiers: .any,
            to: [KarabinerAction(keyCode: "c")]
        )
        let profile = KarabinerProfile(
            name: "pipeline",
            selected: true,
            simpleModifications: [simple],
            complexRules: [KarabinerRule(description: "b→c", manipulators: [manipulator])]
        )
        let resolver = KarabinerResolver(profile: profile)
        let result = resolver.resolve(
            inputKeyCode: "a",
            device: magic,
            physicalModifiers: [],
            variables: KarabinerVariableState()
        )
        XCTAssertTrue(result.usedSimpleModification)
        XCTAssertNotNil(result.matchedManipulator)
        XCTAssertEqual(result.outputKeyCode, "c")
        XCTAssertEqual(result.mainLabel, "C")
    }

    func testComplexRemapsWithVariableIfAndJISShift() throws {
        let resolver = try makeResolver()
        var variables = KarabinerVariableState()
        let layer1 = KarabinerVariableState(values: ["cornix_layer": 1])

        // variable_if fails at 0: normal physical JIS label.
        let y0 = resolver.resolve(inputKeyCode: "y", device: magic, physicalModifiers: [], variables: variables)
        XCTAssertNil(y0.matchedManipulator)
        XCTAssertEqual(y0.mainLabel, "Y")

        // variable_if passes at 1: y → Shift+8 → "(" on JIS.
        let y1 = resolver.resolve(inputKeyCode: "y", device: magic, physicalModifiers: [], variables: layer1)
        XCTAssertEqual(y1.matchedRuleDescription, "Layer 1")
        XCTAssertNotNil(y1.matchedManipulator)
        XCTAssertEqual(y1.outputKeyCode, "8")
        XCTAssertEqual(y1.mainLabel, "(")

        let u1 = resolver.resolve(inputKeyCode: "u", device: magic, physicalModifiers: [], variables: layer1)
        XCTAssertEqual(u1.outputKeyCode, "slash")
        XCTAssertEqual(u1.mainLabel, "/")
        // Physical Shift does not leak into a complex `to` with no modifiers.
        let u1Shift = resolver.resolve(
            inputKeyCode: "u", device: magic, physicalModifiers: ["left_shift"], variables: layer1
        )
        XCTAssertEqual(u1Shift.mainLabel, "/")

        // device_if blocks the built-in-only layer remap for Cornix.
        let yCornix = resolver.resolve(inputKeyCode: "y", device: cornix, physicalModifiers: [], variables: layer1)
        XCTAssertNil(yCornix.matchedManipulator)
        XCTAssertEqual(yCornix.mainLabel, "Y")

        // variable_if layer 2 → arrows.
        variables["cornix_layer"] = 2
        let h2 = resolver.resolve(inputKeyCode: "h", device: magic, physicalModifiers: [], variables: variables)
        XCTAssertEqual(h2.outputKeyCode, "left_arrow")
        XCTAssertEqual(h2.mainLabel, "←")

        // Device-specific complex manipulator: vendor 0x4C4B / product 0x4643 (Cornix).
        let zCornix = resolver.resolve(inputKeyCode: "z", device: cornix, physicalModifiers: [], variables: variables)
        XCTAssertEqual(zCornix.outputKeyCode, "a")
        XCTAssertEqual(zCornix.mainLabel, "A")
        let zMagic = resolver.resolve(inputKeyCode: "z", device: magic, physicalModifiers: [], variables: variables)
        XCTAssertNil(zMagic.matchedManipulator)
        XCTAssertEqual(zMagic.mainLabel, "Z")
    }

    func testVariableUnlessAndUnsupportedConditionsAndSimultaneous() throws {
        let resolver = try makeResolver()
        let unblocked = KarabinerVariableState()
        let blocked = KarabinerVariableState(values: ["blocked": 1])

        let jUnblocked = resolver.resolve(inputKeyCode: "j", device: magic, physicalModifiers: [], variables: unblocked)
        XCTAssertEqual(jUnblocked.outputKeyCode, "2")
        XCTAssertEqual(jUnblocked.mainLabel, "2")
        let jBlocked = resolver.resolve(inputKeyCode: "j", device: magic, physicalModifiers: [], variables: blocked)
        XCTAssertNil(jBlocked.matchedManipulator)
        XCTAssertEqual(jBlocked.mainLabel, "J")

        // Unsupported conditions never match, preventing wrong remaps.
        let n = resolver.resolve(inputKeyCode: "n", device: magic, physicalModifiers: [], variables: unblocked)
        XCTAssertNil(n.matchedManipulator)
        XCTAssertEqual(n.mainLabel, "N")

        // Simultaneous manipulators are parsed but not applied to a single physical key.
        let d = resolver.resolve(inputKeyCode: "d", device: magic, physicalModifiers: [], variables: unblocked)
        XCTAssertNil(d.matchedManipulator)
        XCTAssertEqual(d.mainLabel, "D")
    }

    func testKarabinerModTapHasNoBadgeButVariableHoldDoes() throws {
        let resolver = try makeResolver()
        let empty = KarabinerVariableState()

        // left_control: hold Control, tap Tab (Mod-Tap only) → Tab, no sublabel.
        let modTap = resolver.resolve(inputKeyCode: "left_control", device: magic, physicalModifiers: [], variables: empty)
        XCTAssertEqual(modTap.mainLabel, "Tab")
        XCTAssertNil(modTap.sublabel)
        XCTAssertNil(modTap.layerBadge)
        XCTAssertNotNil(modTap.matchedManipulator)

        // spacebar: hold sets cornix_layer=2, tap sends space → main Space + badge L2.
        let space = resolver.resolve(inputKeyCode: "spacebar", device: magic, physicalModifiers: [], variables: empty)
        XCTAssertEqual(space.mainLabel, "Space")
        XCTAssertEqual(space.sublabel, "L2")
        XCTAssertEqual(space.layerBadge, LayerBadge(variableName: "cornix_layer", value: 2))

        // right_command: hold sets cornix_layer=1, tap sends Return → Return + badge L1.
        let rcmd = resolver.resolve(inputKeyCode: "right_command", device: magic, physicalModifiers: [], variables: empty)
        XCTAssertEqual(rcmd.mainLabel, "Return")
        XCTAssertEqual(rcmd.sublabel, "L1")
        XCTAssertEqual(rcmd.layerBadge?.value, 1)

        // to_if_held_down set_variable also produces a layer badge.
        let f15 = resolver.resolve(inputKeyCode: "f15", device: magic, physicalModifiers: [], variables: empty)
        XCTAssertEqual(f15.mainLabel, "F15")
        XCTAssertEqual(f15.sublabel, "L5")

        // Non-layer variable names include their variable name in the badge.
        let x = resolver.resolve(inputKeyCode: "x", device: magic, physicalModifiers: [], variables: empty)
        XCTAssertEqual(x.sublabel, "plain_var=1")

        // Tap-only set_variable (to_if_alone) never produces a badge.
        let v = resolver.resolve(inputKeyCode: "v", device: magic, physicalModifiers: [], variables: empty)
        XCTAssertEqual(v.mainLabel, "V")
        XCTAssertNil(v.sublabel)
        XCTAssertNil(v.layerBadge)
    }

    func testPressReleaseStateMachineForLayerVariables() throws {
        let resolver = try makeResolver()
        var state = KarabinerState()

        // Hold spacebar → active variable layer 2, tap label remains Space.
        let pressedSpace = resolver.press(
            keyCode: "spacebar", device: magic, physicalModifiers: [], state: &state
        )
        XCTAssertEqual(pressedSpace.label, KarabinerLabel(mainLabel: "Space", sublabel: "L2"))
        XCTAssertEqual(state.variables["cornix_layer"], 2)
        let yLayer2 = resolver.resolve(
            inputKeyCode: "y", device: magic, physicalModifiers: [], variables: state.variables
        )
        XCTAssertEqual(yLayer2.mainLabel, "Y") // y rule only active on layer 1
        let hLayer2 = resolver.resolve(
            inputKeyCode: "h", device: magic, physicalModifiers: [], variables: state.variables
        )
        XCTAssertEqual(hLayer2.mainLabel, "←")

        // Release resets via to_after_key_up.
        resolver.release(keyCode: "spacebar", state: &state)
        XCTAssertEqual(state.variables["cornix_layer"], 0)
        XCTAssertTrue(state.heldManipulators.isEmpty)
        let hBase = resolver.resolve(
            inputKeyCode: "h", device: magic, physicalModifiers: [], variables: state.variables
        )
        XCTAssertEqual(hBase.mainLabel, "H")

        // Hold right_command → layer 1 remaps y → "(".
        let pressedCmd = resolver.press(
            keyCode: "right_command", device: magic, physicalModifiers: [], state: &state
        )
        XCTAssertEqual(pressedCmd.label, KarabinerLabel(mainLabel: "Return", sublabel: "L1"))
        XCTAssertEqual(state.variables["cornix_layer"], 1)
        let yLayer1 = resolver.resolve(
            inputKeyCode: "y", device: magic, physicalModifiers: [], variables: state.variables
        )
        XCTAssertEqual(yLayer1.mainLabel, "(")
        resolver.release(keyCode: "right_command", state: &state)
        XCTAssertEqual(state.variables["cornix_layer"], 0)

        // Mod-Tap never changes variables.
        let variablesBeforeModTap = state.variables
        let pressedModTap = resolver.press(
            keyCode: "left_control", device: magic, physicalModifiers: [], state: &state
        )
        XCTAssertEqual(pressedModTap.label, KarabinerLabel(mainLabel: "Tab", sublabel: nil))
        XCTAssertEqual(state.variables, variablesBeforeModTap)
        resolver.release(keyCode: "left_control", state: &state)
        XCTAssertEqual(state.variables, variablesBeforeModTap)

        // key_up_value on set_variable (f13) resets when released.
        let pressedF13 = resolver.press(keyCode: "f13", device: magic, physicalModifiers: [], state: &state)
        XCTAssertEqual(pressedF13.sublabel, "L1")
        XCTAssertEqual(state.variables["nav_layer"], 1)
        resolver.release(keyCode: "f13", state: &state)
        XCTAssertEqual(state.variables["nav_layer"], 0)

        // to_if_held_down variables apply immediately for overlay feedback and reset
        // via to_after_key_up on release.
        let pressedF15 = resolver.press(keyCode: "f15", device: magic, physicalModifiers: [], state: &state)
        XCTAssertEqual(pressedF15.sublabel, "L5")
        XCTAssertEqual(state.variables["shift_layer"], 5)
        resolver.release(keyCode: "f15", state: &state)
        XCTAssertEqual(state.variables["shift_layer"], 0)

        // A set_variable key that gates variable_unless updates labels while held.
        let pressedK = resolver.press(keyCode: "k", device: magic, physicalModifiers: [], state: &state)
        XCTAssertEqual(pressedK.mainLabel, "K")
        XCTAssertNotNil(pressedK.sublabel)
        XCTAssertEqual(state.variables["blocked"], 1)
        let jWhileBlocked = resolver.resolve(
            inputKeyCode: "j", device: magic, physicalModifiers: [], variables: state.variables
        )
        XCTAssertEqual(jWhileBlocked.mainLabel, "J")
        resolver.release(keyCode: "k", state: &state)
        XCTAssertEqual(state.variables["blocked"], 0)
        let jAfterRelease = resolver.resolve(
            inputKeyCode: "j", device: magic, physicalModifiers: [], variables: state.variables
        )
        XCTAssertEqual(jAfterRelease.mainLabel, "2")

        // Tap-only set_variable is not applied on press.
        let pressedV = resolver.press(keyCode: "v", device: magic, physicalModifiers: [], state: &state)
        XCTAssertEqual(pressedV.mainLabel, "V")
        XCTAssertNil(state.variables.values["tap_layer"])
        resolver.release(keyCode: "v", state: &state)
        XCTAssertNil(state.variables.values["tap_layer"])

        // Releasing a key that was never pressed is a no-op.
        resolver.release(keyCode: "not_pressed", state: &state)
    }

    func testVariableLayerStatusForMenu() {
        var variables = KarabinerVariableState()
        XCTAssertNil(variables.layerStatus)
        variables["cornix_layer"] = 1
        variables["other"] = 9
        XCTAssertEqual(variables.layerStatus, LayerStatus(index: 1, name: "Layer 1", source: .karabiner))
        variables["cornix_layer"] = 2
        XCTAssertEqual(variables.layerStatus?.index, 2)
        variables["cornix_layer"] = 0
        XCTAssertNil(variables.layerStatus)
    }

    func testModifierConditionMatching() {
        let any = KarabinerModifierCondition.any
        XCTAssertTrue(any.isSatisfied(by: []))
        XCTAssertTrue(any.isSatisfied(by: ["left_shift", "left_command"]))
        let strictNone = KarabinerModifierCondition(mandatory: [], optional: nil)
        XCTAssertTrue(strictNone.isSatisfied(by: []))
        XCTAssertFalse(strictNone.isSatisfied(by: ["left_shift"]))
        // Caps Lock and Fn are not treated as blocking optional modifiers.
        XCTAssertTrue(strictNone.isSatisfied(by: ["caps_lock"]))
        XCTAssertTrue(strictNone.isSatisfied(by: ["fn"]))
        let cmdOnly = KarabinerModifierCondition(mandatory: ["left_command"], optional: nil)
        XCTAssertTrue(cmdOnly.isSatisfied(by: ["left_command"]))
        XCTAssertFalse(cmdOnly.isSatisfied(by: ["left_command", "left_shift"]))
        let cmdOptionalShift = KarabinerModifierCondition(mandatory: ["left_command"], optional: ["left_shift"])
        XCTAssertTrue(cmdOptionalShift.isSatisfied(by: ["left_command", "left_shift"]))
        XCTAssertFalse(cmdOptionalShift.isSatisfied(by: ["left_command", "left_option"]))
    }

    func testDeviceIdentifiersMatching() {
        let builtIn = KarabinerDeviceIdentifiers(isBuiltInKeyboard: true, isKeyboard: true)
        XCTAssertTrue(builtIn.matches(magic))
        XCTAssertFalse(builtIn.matches(cornix))

        let cornixIDs = KarabinerDeviceIdentifiers(vendorID: 0x4C4B, productID: 0x4643, isKeyboard: true)
        XCTAssertTrue(cornixIDs.matches(cornix))
        XCTAssertFalse(cornixIDs.matches(magic))

        let productName = KarabinerDeviceIdentifiers(product: "Cornix LP")
        XCTAssertTrue(productName.matches(cornix))
        XCTAssertFalse(productName.matches(magic))

        let empty = KarabinerDeviceIdentifiers()
        XCTAssertFalse(empty.matches(magic))
        XCTAssertFalse(empty.matches(cornix))
    }
}
