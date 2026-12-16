import Foundation

public enum KarabinerParseError: Error, LocalizedError, Equatable {
    case invalidJSON(String)
    case missingProfiles

    public var errorDescription: String? {
        switch self {
        case .invalidJSON(let detail): return "Karabiner JSON を解析できません: \(detail)"
        case .missingProfiles: return "Karabiner JSON に profiles がありません"
        }
    }
}

/// Tolerant, read-only parser for `~/.config/karabiner/karabiner.json`.
/// It never mutates the file and ignores unknown Karabiner extensions safely.
public enum KarabinerParser {
    public static func parse(data: Data) throws -> KarabinerConfig {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw KarabinerParseError.invalidJSON(error.localizedDescription)
        }
        guard let root = object as? [String: Any] else {
            throw KarabinerParseError.missingProfiles
        }
        return try parse(root: root)
    }

    public static func parse(json: Any) throws -> KarabinerConfig {
        guard let root = json as? [String: Any] else {
            throw KarabinerParseError.missingProfiles
        }
        return try parse(root: root)
    }

    private static func parse(root: [String: Any]) throws -> KarabinerConfig {
        guard let profileArray = root["profiles"] as? [Any] else {
            throw KarabinerParseError.missingProfiles
        }
        let profiles = profileArray.compactMap { $0 as? [String: Any] }.map(parseProfile)
        return KarabinerConfig(profiles: profiles)
    }

    private static func parseProfile(_ dict: [String: Any]) -> KarabinerProfile {
        let name = (dict["name"] as? String) ?? "Unnamed profile"
        let selected = boolValue(dict["selected"]) ?? false
        let simple = parseSimpleModifications(dict["simple_modifications"])
        let fnKeys = parseSimpleModifications(dict["fn_function_keys"])
        let complexRules = parseComplexModifications(dict["complex_modifications"])
        let devices = parseDeviceRules(dict["devices"])
        return KarabinerProfile(
            name: name,
            selected: selected,
            simpleModifications: simple,
            complexRules: complexRules,
            deviceRules: devices,
            fnFunctionKeys: fnKeys
        )
    }

    private static func parseComplexModifications(_ raw: Any?) -> [KarabinerRule] {
        guard let dict = raw as? [String: Any],
              let ruleArray = dict["rules"] as? [Any] else {
            return []
        }
        return ruleArray.compactMap { ruleRaw in
            guard let rule = ruleRaw as? [String: Any] else { return nil }
            let description = (rule["description"] as? String) ?? ""
            let manipulatorArray = (rule["manipulators"] as? [Any]) ?? []
            let manipulators = manipulatorArray.compactMap { item -> KarabinerManipulator? in
                guard let manipulator = item as? [String: Any] else { return nil }
                return parseManipulator(manipulator)
            }
            return KarabinerRule(description: description, manipulators: manipulators)
        }
    }

    private static func parseManipulator(_ dict: [String: Any]) -> KarabinerManipulator? {
        let type = (dict["type"] as? String) ?? "basic"
        let from = dict["from"] as? [String: Any] ?? [:]
        let fromKeyCode = from["key_code"] as? String
        let fromHasSimultaneous = from["simultaneous"] != nil
        let fromModifiers = parseModifierCondition(from["modifiers"])
        // A manipulator without any recognized from key cannot be resolved for a
        // single physical key. Keep it in the model for inspection, but the resolver
        // only matches key_code-based basic manipulators.
        let to = parseActions(dict["to"])
        let toIfAlone = dict["to_if_alone"].flatMap { parseOptionalActions($0) }
        let toIfHeldDown = dict["to_if_held_down"].flatMap { parseOptionalActions($0) }
        let toAfterKeyUp = dict["to_after_key_up"].flatMap { parseOptionalActions($0) }
        let conditions = parseConditions(dict["conditions"])
        let parameters = parseIntDictionary(dict["parameters"])
        return KarabinerManipulator(
            type: type,
            fromKeyCode: fromKeyCode,
            fromModifiers: fromModifiers,
            fromHasSimultaneous: fromHasSimultaneous,
            to: to,
            toIfAlone: toIfAlone,
            toIfHeldDown: toIfHeldDown,
            toAfterKeyUp: toAfterKeyUp,
            conditions: conditions,
            parameters: parameters
        )
    }

    private static func parseModifierCondition(_ raw: Any?) -> KarabinerModifierCondition? {
        guard let dict = raw as? [String: Any] else { return nil }
        let mandatory = stringArray(dict["mandatory"])
        let optional: [String]? = dict["optional"] == nil ? nil : stringArray(dict["optional"])
        if mandatory.isEmpty && optional == nil {
            return nil
        }
        return KarabinerModifierCondition(mandatory: mandatory, optional: optional)
    }

    private static func parseOptionalActions(_ raw: Any) -> [KarabinerAction]? {
        if raw is NSNull { return nil }
        let actions = parseActions(raw)
        return actions.isEmpty ? nil : actions
    }

    private static func parseActions(_ raw: Any?) -> [KarabinerAction] {
        guard let raw else { return [] }
        if let array = raw as? [Any] {
            return array.compactMap { parseAction($0) }
        }
        if let single = parseAction(raw) {
            return [single]
        }
        return []
    }

    private static func parseAction(_ raw: Any) -> KarabinerAction? {
        guard let dict = raw as? [String: Any] else { return nil }
        let keyCode = dict["key_code"] as? String
        let consumerKeyCode = dict["consumer_key_code"] as? String
        let modifiers = stringArray(dict["modifiers"])
        var assignment: KarabinerVariableAssignment?
        if let variable = dict["set_variable"] as? [String: Any],
           let name = variable["name"] as? String,
           let value = intValue(variable["value"]) {
            let keyUpValue = intValue(variable["key_up_value"])
            assignment = KarabinerVariableAssignment(name: name, value: value, keyUpValue: keyUpValue)
        }
        let knownKeys: Set<String> = ["key_code", "consumer_key_code", "modifiers", "set_variable"]
        let isOther = !Set(dict.keys).isSubset(of: knownKeys)
        if keyCode == nil && consumerKeyCode == nil && assignment == nil && !isOther {
            return nil
        }
        return KarabinerAction(
            keyCode: keyCode,
            consumerKeyCode: consumerKeyCode,
            modifiers: modifiers,
            setVariable: assignment,
            isOther: isOther
        )
    }

    private static func parseConditions(_ raw: Any?) -> [KarabinerCondition] {
        guard let array = raw as? [Any] else { return [] }
        var conditions: [KarabinerCondition] = []
        for item in array {
            guard let dict = item as? [String: Any] else { continue }
            let type = (dict["type"] as? String) ?? ""
            switch type {
            case "variable_if":
                if let name = dict["name"] as? String, let value = intValue(dict["value"]) {
                    conditions.append(.variableIf(name: name, value: value))
                } else {
                    conditions.append(.unsupported(type: type))
                }
            case "variable_unless":
                if let name = dict["name"] as? String, let value = intValue(dict["value"]) {
                    conditions.append(.variableUnless(name: name, value: value))
                } else {
                    conditions.append(.unsupported(type: type))
                }
            case "device_if":
                conditions.append(.deviceIf(identifiers: parseIdentifierList(dict["identifiers"])))
            case "device_unless":
                conditions.append(.deviceUnless(identifiers: parseIdentifierList(dict["identifiers"])))
            default:
                conditions.append(.unsupported(type: type.isEmpty ? "unknown" : type))
            }
        }
        return conditions
    }

    private static func parseIdentifierList(_ raw: Any?) -> [KarabinerDeviceIdentifiers] {
        if let array = raw as? [Any] {
            return array.compactMap { parseIdentifiers($0) }
        }
        if let single = parseIdentifiers(raw) {
            return [single]
        }
        return []
    }

    private static func parseIdentifiers(_ raw: Any?) -> KarabinerDeviceIdentifiers? {
        guard let dict = raw as? [String: Any] else { return nil }
        let identifiers = KarabinerDeviceIdentifiers(
            vendorID: intValue(dict["vendor_id"]),
            productID: intValue(dict["product_id"]),
            isBuiltInKeyboard: boolValue(dict["is_built_in_keyboard"]),
            isKeyboard: boolValue(dict["is_keyboard"]),
            product: dict["product"] as? String,
            locationID: intValue(dict["location_id"])
        )
        return identifiers.hasAnyRecognizedConstraint ? identifiers : nil
    }

    private static func parseSimpleModifications(_ raw: Any?) -> [KarabinerSimpleModification] {
        guard let array = raw as? [Any] else { return [] }
        return array.compactMap { item in
            guard let dict = item as? [String: Any],
                  let from = dict["from"] as? [String: Any],
                  let fromKeyCode = from["key_code"] as? String else {
                return nil
            }
            let fromModifiers = parseModifierCondition(from["modifiers"])
            let actions = parseActions(dict["to"])
            // For simple remaps, the display-relevant output is the last action with a key.
            let primary = actions.last(where: \.hasKeyOutput)
            let disabled = boolValue(dict["enabled"]) == false
            return KarabinerSimpleModification(
                fromKeyCode: fromKeyCode,
                fromModifiers: fromModifiers,
                toKeyCode: primary?.keyCode,
                toConsumerKeyCode: primary?.consumerKeyCode,
                toModifiers: primary?.modifiers ?? [],
                isDisabled: disabled
            )
        }
    }

    private static func parseDeviceRules(_ raw: Any?) -> [KarabinerDeviceRule] {
        guard let array = raw as? [Any] else { return [] }
        return array.compactMap { item in
            guard let dict = item as? [String: Any] else { return nil }
            let identifiers = parseIdentifierList(dict["identifiers"])
            // Karabiner device entries may omit identifiers for a "all devices" entry;
            // skipped entries simply never match.
            guard !identifiers.isEmpty else { return nil }
            let description = dict["description"] as? String
            return KarabinerDeviceRule(
                identifiers: identifiers,
                description: description,
                simpleModifications: parseSimpleModifications(dict["simple_modifications"]),
                complexRules: parseComplexModifications(dict["complex_modifications"]),
                fnFunctionKeys: parseSimpleModifications(dict["fn_function_keys"])
            )
        }
    }

    private static func stringArray(_ raw: Any?) -> [String] {
        if let array = raw as? [Any] {
            return array.compactMap { $0 as? String }
        }
        if let single = raw as? String {
            return [single]
        }
        return []
    }

    private static func parseIntDictionary(_ raw: Any?) -> [String: Int] {
        guard let dict = raw as? [String: Any] else { return [:] }
        var result: [String: Int] = [:]
        for (key, value) in dict {
            if let int = intValue(value) { result[key] = int }
        }
        return result
    }

    private static func intValue(_ raw: Any?) -> Int? {
        guard let raw else { return nil }
        if let bool = raw as? Bool {
            return bool ? 1 : 0
        }
        if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue ? 1 : 0
            }
            return number.intValue
        }
        if let string = raw as? String {
            return Int(string)
        }
        return nil
    }

    private static func boolValue(_ raw: Any?) -> Bool? {
        guard let raw else { return nil }
        if let bool = raw as? Bool { return bool }
        if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue
            }
        }
        if let string = raw as? String {
            if string.lowercased() == "true" { return true }
            if string.lowercased() == "false" { return false }
        }
        return nil
    }
}
