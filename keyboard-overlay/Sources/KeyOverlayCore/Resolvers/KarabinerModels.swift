import Foundation

public struct KarabinerConfig: Equatable, Sendable {
    public let profiles: [KarabinerProfile]

    public init(profiles: [KarabinerProfile]) {
        self.profiles = profiles
    }

    public static let empty = KarabinerConfig(profiles: [])

    public var selectedProfile: KarabinerProfile? {
        profiles.first(where: \.selected) ?? profiles.first
    }
}

public struct KarabinerProfile: Equatable, Sendable {
    public let name: String
    public let selected: Bool
    public let simpleModifications: [KarabinerSimpleModification]
    public let complexRules: [KarabinerRule]
    public let deviceRules: [KarabinerDeviceRule]
    public let fnFunctionKeys: [KarabinerSimpleModification]

    public init(
        name: String,
        selected: Bool,
        simpleModifications: [KarabinerSimpleModification] = [],
        complexRules: [KarabinerRule] = [],
        deviceRules: [KarabinerDeviceRule] = [],
        fnFunctionKeys: [KarabinerSimpleModification] = []
    ) {
        self.name = name
        self.selected = selected
        self.simpleModifications = simpleModifications
        self.complexRules = complexRules
        self.deviceRules = deviceRules
        self.fnFunctionKeys = fnFunctionKeys
    }
}

public struct KarabinerModifierCondition: Equatable, Sendable {
    public let mandatory: [String]
    public let optional: [String]?

    public init(mandatory: [String] = [], optional: [String]? = nil) {
        self.mandatory = mandatory
        self.optional = optional
    }

    public static let any = KarabinerModifierCondition(mandatory: [], optional: ["any"])

    /// Whether the pressed modifier set satisfies this `from.modifiers` condition.
    /// `optional: ["any"]` allows any extra modifiers; otherwise extra modifiers are
    /// rejected, mirroring Karabiner's event matching.
    public func isSatisfied(by pressed: Set<String>) -> Bool {
        let required = Set(mandatory.filter { $0 != "any" })
        guard required.isSubset(of: pressed) else { return false }
        if let optional, optional.contains("any") {
            return true
        }
        var allowed = required
        if let optional {
            allowed.formUnion(optional.filter { $0 != "any" })
        }
        // Modifier state for matching ignores Caps Lock and Fn for the optional check:
        // Karabiner reports them separately and they are not part of most conditions.
        let nonToggleModifiers = pressed.filter { $0 != "caps_lock" && $0 != "fn" }
        return nonToggleModifiers.subtracting(allowed).isEmpty
    }
}

public struct KarabinerVariableAssignment: Equatable, Sendable {
    public let name: String
    public let value: Int
    public let keyUpValue: Int?

    public init(name: String, value: Int, keyUpValue: Int? = nil) {
        self.name = name
        self.value = value
        self.keyUpValue = keyUpValue
    }
}

/// One entry in `to`, `to_if_alone`, `to_if_held_down`, or `to_after_key_up`.
public struct KarabinerAction: Equatable, Sendable {
    public let keyCode: String?
    public let consumerKeyCode: String?
    public let modifiers: [String]
    public let setVariable: KarabinerVariableAssignment?
    public let isOther: Bool

    public init(
        keyCode: String? = nil,
        consumerKeyCode: String? = nil,
        modifiers: [String] = [],
        setVariable: KarabinerVariableAssignment? = nil,
        isOther: Bool = false
    ) {
        self.keyCode = keyCode
        self.consumerKeyCode = consumerKeyCode
        self.modifiers = modifiers
        self.setVariable = setVariable
        self.isOther = isOther
    }

    public var hasKeyOutput: Bool {
        keyCode != nil || consumerKeyCode != nil
    }
}

public enum KarabinerCondition: Equatable, Sendable {
    case variableIf(name: String, value: Int)
    case variableUnless(name: String, value: Int)
    case deviceIf(identifiers: [KarabinerDeviceIdentifiers])
    case deviceUnless(identifiers: [KarabinerDeviceIdentifiers])
    case unsupported(type: String)
}

public struct KarabinerManipulator: Equatable, Sendable {
    public let type: String
    public let fromKeyCode: String?
    public let fromModifiers: KarabinerModifierCondition?
    public let fromHasSimultaneous: Bool
    public let to: [KarabinerAction]
    public let toIfAlone: [KarabinerAction]?
    public let toIfHeldDown: [KarabinerAction]?
    public let toAfterKeyUp: [KarabinerAction]?
    public let conditions: [KarabinerCondition]
    public let parameters: [String: Int]

    public init(
        type: String = "basic",
        fromKeyCode: String?,
        fromModifiers: KarabinerModifierCondition? = nil,
        fromHasSimultaneous: Bool = false,
        to: [KarabinerAction] = [],
        toIfAlone: [KarabinerAction]? = nil,
        toIfHeldDown: [KarabinerAction]? = nil,
        toAfterKeyUp: [KarabinerAction]? = nil,
        conditions: [KarabinerCondition] = [],
        parameters: [String: Int] = [:]
    ) {
        self.type = type
        self.fromKeyCode = fromKeyCode
        self.fromModifiers = fromModifiers
        self.fromHasSimultaneous = fromHasSimultaneous
        self.to = to
        self.toIfAlone = toIfAlone
        self.toIfHeldDown = toIfHeldDown
        self.toAfterKeyUp = toAfterKeyUp
        self.conditions = conditions
        self.parameters = parameters
    }

    /// Variable assignments that make this key a hold-layer key:
    /// `set_variable` with a non-zero value in `to` or `to_if_held_down`.
    /// Tap-only (`to_if_alone`) assignments and reset-to-zero assignments do not
    /// produce a badge.
    public var holdLayerAssignments: [KarabinerVariableAssignment] {
        var result: [KarabinerVariableAssignment] = []
        func collect(_ actions: [KarabinerAction]) {
            for action in actions {
                guard let assignment = action.setVariable, assignment.value != 0 else { continue }
                if !result.contains(where: { $0.name == assignment.name && $0.value == assignment.value }) {
                    result.append(assignment)
                }
            }
        }
        collect(to)
        if let toIfHeldDown { collect(toIfHeldDown) }
        return result
    }

    /// All Key Up actions relevant to releasing this manipulator.
    public var keyUpActions: [KarabinerAction] {
        (toAfterKeyUp ?? []) + to.filter { $0.setVariable?.keyUpValue != nil }
    }
}

public struct KarabinerRule: Equatable, Sendable {
    public let description: String
    public let manipulators: [KarabinerManipulator]

    public init(description: String, manipulators: [KarabinerManipulator]) {
        self.description = description
        self.manipulators = manipulators
    }
}

public struct KarabinerSimpleModification: Equatable, Sendable {
    public let fromKeyCode: String
    public let fromModifiers: KarabinerModifierCondition?
    public let toKeyCode: String?
    public let toConsumerKeyCode: String?
    public let toModifiers: [String]
    public let isDisabled: Bool

    public init(
        fromKeyCode: String,
        fromModifiers: KarabinerModifierCondition? = nil,
        toKeyCode: String? = nil,
        toConsumerKeyCode: String? = nil,
        toModifiers: [String] = [],
        isDisabled: Bool = false
    ) {
        self.fromKeyCode = fromKeyCode
        self.fromModifiers = fromModifiers
        self.toKeyCode = toKeyCode
        self.toConsumerKeyCode = toConsumerKeyCode
        self.toModifiers = toModifiers
        self.isDisabled = isDisabled
    }
}

public struct KarabinerDeviceIdentifiers: Equatable, Sendable {
    public let vendorID: Int?
    public let productID: Int?
    public let isBuiltInKeyboard: Bool?
    public let isKeyboard: Bool?
    public let product: String?
    public let locationID: Int?
    public let hasAnyRecognizedConstraint: Bool

    public init(
        vendorID: Int? = nil,
        productID: Int? = nil,
        isBuiltInKeyboard: Bool? = nil,
        isKeyboard: Bool? = nil,
        product: String? = nil,
        locationID: Int? = nil
    ) {
        self.vendorID = vendorID
        self.productID = productID
        self.isBuiltInKeyboard = isBuiltInKeyboard
        self.isKeyboard = isKeyboard
        self.product = product
        self.locationID = locationID
        self.hasAnyRecognizedConstraint = vendorID != nil || productID != nil
            || isBuiltInKeyboard != nil || isKeyboard != nil || product != nil || locationID != nil
    }

    public func matches(_ device: HIDDeviceInfo) -> Bool {
        guard hasAnyRecognizedConstraint else { return false }
        if let vendorID, vendorID != device.vendorID { return false }
        if let productID, productID != device.productID { return false }
        if let isBuiltInKeyboard, isBuiltInKeyboard != device.isBuiltIn { return false }
        if let isKeyboard, isKeyboard != true { return false }
        if let product, product.caseInsensitiveCompare(device.productName) != .orderedSame { return false }
        if let locationID, locationID != device.locationID { return false }
        return true
    }
}

public struct KarabinerDeviceRule: Equatable, Sendable {
    public let identifiers: [KarabinerDeviceIdentifiers]
    public let description: String?
    public let simpleModifications: [KarabinerSimpleModification]
    public let complexRules: [KarabinerRule]
    public let fnFunctionKeys: [KarabinerSimpleModification]

    public init(
        identifiers: [KarabinerDeviceIdentifiers],
        description: String? = nil,
        simpleModifications: [KarabinerSimpleModification] = [],
        complexRules: [KarabinerRule] = [],
        fnFunctionKeys: [KarabinerSimpleModification] = []
    ) {
        self.identifiers = identifiers
        self.description = description
        self.simpleModifications = simpleModifications
        self.complexRules = complexRules
        self.fnFunctionKeys = fnFunctionKeys
    }

    public func matches(_ device: HIDDeviceInfo) -> Bool {
        identifiers.contains { $0.matches(device) }
    }
}
