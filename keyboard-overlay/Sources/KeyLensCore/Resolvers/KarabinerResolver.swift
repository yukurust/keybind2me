import Foundation

public struct KarabinerVariableState: Equatable, Sendable {
    public var values: [String: Int]

    public init(values: [String: Int] = [:]) {
        self.values = values
    }

    public subscript(name: String) -> Int {
        get { values[name] ?? 0 }
        set { values[name] = newValue }
    }

    /// Finds the active Karabiner variable layer, if any. Variables whose names
    /// contain "layer" (or "レイヤー") with a value greater than zero are treated as
    /// layer variables. The highest active value wins.
    public var activeLayerVariable: (name: String, value: Int)? {
        let layers = values.filter { name, value in
            guard value > 0 else { return false }
            let lower = name.lowercased()
            return lower.contains("layer") || lower.contains("レイヤー")
        }
        return layers.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }.first.map { ($0.key, $0.value) }
    }

    public var layerStatus: LayerStatus? {
        guard let active = activeLayerVariable else { return nil }
        return LayerStatus(index: active.value, name: "Layer \(active.value)", source: .karabiner)
    }
}

public struct KarabinerLabel: Equatable, Sendable {
    public let mainLabel: String
    public let sublabel: String?

    public init(mainLabel: String, sublabel: String? = nil) {
        self.mainLabel = mainLabel
        self.sublabel = sublabel
    }
}

public struct KarabinerKeyResolution: Equatable, Sendable {
    public let inputKeyCode: String
    public let outputKeyCode: String?
    public let outputConsumerKeyCode: String?
    public let outputModifiers: Set<String>
    public let sublabel: String?
    public let layerBadge: LayerBadge?
    public let matchedRuleDescription: String?
    public let matchedManipulator: KarabinerManipulator?
    public let usedSimpleModification: Bool
    public let isDisabled: Bool

    public init(
        inputKeyCode: String,
        outputKeyCode: String?,
        outputConsumerKeyCode: String?,
        outputModifiers: Set<String>,
        sublabel: String? = nil,
        layerBadge: LayerBadge? = nil,
        matchedRuleDescription: String? = nil,
        matchedManipulator: KarabinerManipulator? = nil,
        usedSimpleModification: Bool = false,
        isDisabled: Bool = false
    ) {
        self.inputKeyCode = inputKeyCode
        self.outputKeyCode = outputKeyCode
        self.outputConsumerKeyCode = outputConsumerKeyCode
        self.outputModifiers = outputModifiers
        self.sublabel = sublabel
        self.layerBadge = layerBadge
        self.matchedRuleDescription = matchedRuleDescription
        self.matchedManipulator = matchedManipulator
        self.usedSimpleModification = usedSimpleModification
        self.isDisabled = isDisabled
    }

    public var isShifted: Bool {
        !outputModifiers.isDisjoint(with: JISKeyTable.shiftModifierKeyCodes)
    }

    public var mainLabel: String {
        if isDisabled && outputKeyCode == nil && outputConsumerKeyCode == nil {
            return "—"
        }
        if let outputConsumerKeyCode {
            return JISKeyTable.label(forConsumerKeyCode: outputConsumerKeyCode)
        }
        if let outputKeyCode {
            return JISKeyTable.label(for: outputKeyCode, shifted: isShifted)
        }
        return JISKeyTable.label(for: inputKeyCode, shifted: isShifted)
    }

    public var label: KarabinerLabel {
        KarabinerLabel(mainLabel: mainLabel, sublabel: sublabel)
    }

    public var outputHIDUsage: UInt32? {
        guard let outputKeyCode else { return nil }
        return JISKeyTable.hidUsageByKeyCode[outputKeyCode]
    }
}

public struct KarabinerHeldManipulator: Equatable, Sendable {
    public let manipulator: KarabinerManipulator
    public let device: HIDDeviceInfo
    public let modifiersAtPress: Set<String>

    public init(manipulator: KarabinerManipulator, device: HIDDeviceInfo, modifiersAtPress: Set<String>) {
        self.manipulator = manipulator
        self.device = device
        self.modifiersAtPress = modifiersAtPress
    }
}

/// Mutable state carried across key press/release for Karabiner variable and
/// hold-layer resolution.
public struct KarabinerState: Equatable, Sendable {
    public var variables: KarabinerVariableState
    public var heldManipulators: [String: KarabinerHeldManipulator]

    public init(
        variables: KarabinerVariableState = KarabinerVariableState(),
        heldManipulators: [String: KarabinerHeldManipulator] = [:]
    ) {
        self.variables = variables
        self.heldManipulators = heldManipulators
    }
}

/// Read-only Karabiner remap + variable layer resolution engine.
public struct KarabinerResolver: Sendable {
    public let profile: KarabinerProfile?

    public init(config: KarabinerConfig) {
        self.profile = config.selectedProfile
    }

    public init(profile: KarabinerProfile?) {
        self.profile = profile
    }

    // MARK: - Display resolution pipeline

    /// Runs simple modifications (device-specific first, then profile), then complex
    /// modifications, then converts the final key to a JIS label.
    public func resolve(
        inputKeyCode: String,
        device: HIDDeviceInfo,
        physicalModifiers: Set<String>,
        variables: KarabinerVariableState
    ) -> KarabinerKeyResolution {
        let physical = physicalModifiers

        // 1. simple_modifications: device-specific overrides profile-level.
        let simpleMatch = findSimpleModification(for: inputKeyCode, device: device, physicalModifiers: physical)
        var currentKeyCode: String? = inputKeyCode
        var currentConsumer: String?
        var currentModifiers: Set<String> = physical
        var usedSimple = false
        var disabled = false

        if let simpleMatch {
            let simple = simpleMatch.modification
            usedSimple = true
            if let toKeyCode = simple.toKeyCode {
                currentKeyCode = toKeyCode
                currentConsumer = nil
                currentModifiers = simple.toModifiers.isEmpty ? physical : Set(simple.toModifiers)
            } else if let toConsumer = simple.toConsumerKeyCode {
                currentKeyCode = nil
                currentConsumer = toConsumer
                currentModifiers = Set(simple.toModifiers)
            } else {
                // A simple remap with no output disables the key.
                currentKeyCode = nil
                currentConsumer = nil
                currentModifiers = []
                disabled = true
            }
        }

        // 2. complex_modifications: only key_code based basic manipulators can be
        // evaluated for a single physical key. First matching manipulator wins.
        if let keyCode = currentKeyCode {
            if let matched = findManipulator(
                for: keyCode,
                device: device,
                physicalModifiers: physical,
                variables: variables
            ) {
                let manipulator = matched.manipulator
                let holdAssignments = manipulator.holdLayerAssignments
                let layerBadge = holdAssignments.first.map {
                    LayerBadge(variableName: $0.name, value: $0.value)
                }
                let sublabel = layerBadge?.displayText

                // Main label is the tap key (to_if_alone) when present; layer-only
                // manipulators fall back to `to`, then to_if_held_down, then the
                // original physical key.
                let chosenPrimary: (action: KarabinerAction, source: [KarabinerAction])?
                if let alone = manipulator.toIfAlone,
                   let primary = primaryKeyAction(in: alone) {
                    chosenPrimary = (primary, alone)
                } else if let primary = primaryKeyAction(in: manipulator.to) {
                    chosenPrimary = (primary, manipulator.to)
                } else if let heldDown = manipulator.toIfHeldDown,
                          let primary = primaryKeyAction(in: heldDown) {
                    chosenPrimary = (primary, heldDown)
                } else {
                    chosenPrimary = nil
                }

                if let chosenPrimary {
                    let modifiers = effectiveModifiers(for: chosenPrimary.action, in: chosenPrimary.source)
                    return KarabinerKeyResolution(
                        inputKeyCode: inputKeyCode,
                        outputKeyCode: chosenPrimary.action.keyCode,
                        outputConsumerKeyCode: chosenPrimary.action.consumerKeyCode,
                        outputModifiers: modifiers,
                        sublabel: sublabel,
                        layerBadge: layerBadge,
                        matchedRuleDescription: matched.ruleDescription,
                        matchedManipulator: manipulator,
                        usedSimpleModification: usedSimple,
                        isDisabled: false
                    )
                }

                // Manipulator has no key output at all (e.g. only set_variable):
                // show the input key (with physical Shift) plus the layer badge.
                return KarabinerKeyResolution(
                    inputKeyCode: inputKeyCode,
                    outputKeyCode: keyCode,
                    outputConsumerKeyCode: nil,
                    outputModifiers: physical,
                    sublabel: sublabel,
                    layerBadge: layerBadge,
                    matchedRuleDescription: matched.ruleDescription,
                    matchedManipulator: manipulator,
                    usedSimpleModification: usedSimple,
                    isDisabled: false
                )
            }
        }

        // 3. No complex manipulator matched.
        if disabled {
            return KarabinerKeyResolution(
                inputKeyCode: inputKeyCode,
                outputKeyCode: nil,
                outputConsumerKeyCode: nil,
                outputModifiers: [],
                usedSimpleModification: usedSimple,
                isDisabled: true
            )
        }
        if let currentConsumer {
            return KarabinerKeyResolution(
                inputKeyCode: inputKeyCode,
                outputKeyCode: nil,
                outputConsumerKeyCode: currentConsumer,
                outputModifiers: currentModifiers,
                usedSimpleModification: usedSimple
            )
        }
        return KarabinerKeyResolution(
            inputKeyCode: inputKeyCode,
            outputKeyCode: currentKeyCode,
            outputConsumerKeyCode: nil,
            outputModifiers: currentModifiers,
            usedSimpleModification: usedSimple,
            isDisabled: disabled
        )
    }

    // MARK: - Stateful press / release

    /// Resolves and applies press-time variable changes (including `to_if_held_down`
    /// set_variable assignments, applied immediately so layer feedback is instant).
    @discardableResult
    public func press(
        keyCode: String,
        device: HIDDeviceInfo,
        physicalModifiers: Set<String>,
        state: inout KarabinerState
    ) -> KarabinerKeyResolution {
        let resolution = resolve(
            inputKeyCode: keyCode,
            device: device,
            physicalModifiers: physicalModifiers,
            variables: state.variables
        )
        guard let manipulator = resolution.matchedManipulator else {
            return resolution
        }
        state.heldManipulators[keyCode] = KarabinerHeldManipulator(
            manipulator: manipulator,
            device: device,
            modifiersAtPress: physicalModifiers
        )
        applyPressVariables(actions: manipulator.to, to: &state.variables)
        if let heldDown = manipulator.toIfHeldDown {
            applyPressVariables(actions: heldDown, to: &state.variables)
        }
        return resolution
    }

    /// Applies key-up variable changes: `key_up_value` on press-time set_variable
    /// actions, then `to_after_key_up` actions (e.g. resetting a layer to 0).
    public func release(
        keyCode: String,
        state: inout KarabinerState
    ) {
        guard let held = state.heldManipulators.removeValue(forKey: keyCode) else { return }
        let manipulator = held.manipulator
        // key_up_value on any set_variable in to / to_if_held_down
        let pressActions = manipulator.to + (manipulator.toIfHeldDown ?? [])
        for action in pressActions {
            guard let assignment = action.setVariable, let keyUpValue = assignment.keyUpValue else { continue }
            state.variables[assignment.name] = keyUpValue
        }
        // to_after_key_up actions
        for action in manipulator.toAfterKeyUp ?? [] {
            guard let assignment = action.setVariable else { continue }
            state.variables[assignment.name] = assignment.value
        }
    }

    /// Resets all per-key held records without touching variables (used on permission
    /// loss, monitoring disable, or preview teardown).
    public func clearHeldState(_ state: inout KarabinerState) {
        state.heldManipulators.removeAll()
    }

    // MARK: - Lookup helpers

    private func applyPressVariables(actions: [KarabinerAction], to variables: inout KarabinerVariableState) {
        for action in actions {
            guard let assignment = action.setVariable else { continue }
            variables[assignment.name] = assignment.value
        }
    }

    private func findSimpleModification(
        for keyCode: String,
        device: HIDDeviceInfo,
        physicalModifiers: Set<String>
    ) -> (modification: KarabinerSimpleModification, deviceSpecific: Bool)? {
        guard let profile else { return nil }
        for deviceRule in profile.deviceRules where deviceRule.matches(device) {
            if let found = deviceRule.simpleModifications.first(where: {
                matchesSimple($0, keyCode: keyCode, physicalModifiers: physicalModifiers)
            }) {
                return (found, true)
            }
        }
        if let found = profile.simpleModifications.first(where: {
            matchesSimple($0, keyCode: keyCode, physicalModifiers: physicalModifiers)
        }) {
            return (found, false)
        }
        return nil
    }

    private func matchesSimple(
        _ modification: KarabinerSimpleModification,
        keyCode: String,
        physicalModifiers: Set<String>
    ) -> Bool {
        guard !modification.isDisabled, modification.fromKeyCode == keyCode else { return false }
        if let fromModifiers = modification.fromModifiers {
            return fromModifiers.isSatisfied(by: physicalModifiers)
        }
        return true
    }

    private func findManipulator(
        for keyCode: String,
        device: HIDDeviceInfo,
        physicalModifiers: Set<String>,
        variables: KarabinerVariableState
    ) -> (manipulator: KarabinerManipulator, ruleDescription: String?)? {
        guard let profile else { return nil }
        // Device-specific complex rules (if present) are checked first.
        for deviceRule in profile.deviceRules where deviceRule.matches(device) {
            for rule in deviceRule.complexRules {
                for manipulator in rule.manipulators where matchesManipulator(
                    manipulator,
                    keyCode: keyCode,
                    device: device,
                    physicalModifiers: physicalModifiers,
                    variables: variables
                ) {
                    return (manipulator, rule.description)
                }
            }
        }
        for rule in profile.complexRules {
            for manipulator in rule.manipulators where matchesManipulator(
                manipulator,
                keyCode: keyCode,
                device: device,
                physicalModifiers: physicalModifiers,
                variables: variables
            ) {
                return (manipulator, rule.description)
            }
        }
        return nil
    }

    private func matchesManipulator(
        _ manipulator: KarabinerManipulator,
        keyCode: String,
        device: HIDDeviceInfo,
        physicalModifiers: Set<String>,
        variables: KarabinerVariableState
    ) -> Bool {
        guard manipulator.type.isEmpty || manipulator.type == "basic" else { return false }
        guard !manipulator.fromHasSimultaneous else { return false }
        guard let fromKeyCode = manipulator.fromKeyCode, fromKeyCode == keyCode else { return false }
        // When from.modifiers is omitted, Karabiner matches only the unmodified key.
        let modifierCondition = manipulator.fromModifiers
            ?? KarabinerModifierCondition(mandatory: [], optional: nil)
        guard modifierCondition.isSatisfied(by: physicalModifiers) else { return false }
        for condition in manipulator.conditions {
            switch condition {
            case .variableIf(let name, let value):
                if variables[name] != value { return false }
            case .variableUnless(let name, let value):
                if variables[name] == value { return false }
            case .deviceIf(let identifiers):
                if !identifiers.contains(where: { $0.matches(device) }) { return false }
            case .deviceUnless(let identifiers):
                if identifiers.contains(where: { $0.matches(device) }) { return false }
            case .unsupported:
                return false
            }
        }
        return true
    }

    /// Picks the last action with a key/consumer output. Sequences such as
    /// `[left_shift, 2]` therefore display the final key (`2`).
    private func primaryKeyAction(in actions: [KarabinerAction]) -> KarabinerAction? {
        actions.last(where: \.hasKeyOutput)
    }

    private func effectiveModifiers(
        for action: KarabinerAction,
        in actions: [KarabinerAction]
    ) -> Set<String> {
        var modifiers = Set(action.modifiers)
        guard let actionIndex = actions.firstIndex(where: { $0 == action }) else {
            return modifiers
        }
        // Handle sequences where Shift is emitted as a separate preceding action.
        for preceding in actions[..<actionIndex] {
            if let keyCode = preceding.keyCode,
               JISKeyTable.shiftModifierKeyCodes.contains(keyCode) {
                modifiers.insert(keyCode)
            }
        }
        return modifiers
    }
}

public extension KarabinerResolver {
    /// Convenience: label for a key after applying simple + complex remaps and active
    /// variable layers, using only the current variable state (no mutation).
    func label(
        for inputKeyCode: String,
        device: HIDDeviceInfo,
        physicalModifiers: Set<String>,
        variables: KarabinerVariableState
    ) -> KarabinerLabel {
        resolve(
            inputKeyCode: inputKeyCode,
            device: device,
            physicalModifiers: physicalModifiers,
            variables: variables
        ).label
    }
}
