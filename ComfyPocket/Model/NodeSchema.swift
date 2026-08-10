import Foundation

/// What kind of control an input deserves on screen.
enum InputKind: Hashable, Sendable {
    case int(min: Double?, max: Double?, step: Double?)
    case float(min: Double?, max: Double?, step: Double?)
    case string(multiline: Bool)
    case boolean
    case combo(choices: [String])
    /// A wire from another node (MODEL, CLIP, LATENT…). Not editable here.
    case connection(type: String)

    var isEditable: Bool {
        if case .connection = self { return false }
        return true
    }
}

struct InputSpec: Hashable, Identifiable, Sendable {
    var name: String
    var kind: InputKind
    var isRequired: Bool
    var defaultValue: JSONValue?
    var tooltip: String?
    var id: String { name }
}

/// One entry from `/object_info` — the server's own description of a node.
struct NodeSchema: Hashable, Sendable {
    var name: String
    var displayName: String
    var category: String
    var summary: String?
    var isOutputNode: Bool
    var inputs: [InputSpec]

    func spec(for inputName: String) -> InputSpec? {
        inputs.first { $0.name == inputName }
    }

    /// Widget names in the server's declared order, so a KSampler reads
    /// seed → steps → cfg → sampler like it does on the desktop.
    var orderedInputNames: [String] { inputs.map(\.name) }
}

// MARK: - Parsing

extension NodeSchema {
    /// `/object_info` mixes several schema generations, so parse defensively
    /// and fall back rather than throwing away a whole node definition.
    static func parse(name: String, raw: JSONValue) -> NodeSchema? {
        guard let object = raw.objectValue else { return nil }

        let inputSection = object["input"]?.objectValue ?? [:]
        let order = object["input_order"]?.objectValue

        var specs: [InputSpec] = []
        for group in ["required", "optional"] {
            guard let entries = inputSection[group]?.objectValue else { continue }
            let names = order?[group]?.arrayValue?.compactMap(\.stringValue)
                ?? entries.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            for inputName in names {
                guard let descriptor = entries[inputName] else { continue }
                specs.append(
                    parseInput(name: inputName, descriptor: descriptor, isRequired: group == "required")
                )
            }
        }

        return NodeSchema(
            name: name,
            displayName: object["display_name"]?.stringValue ?? name,
            category: object["category"]?.stringValue ?? "",
            summary: object["description"]?.stringValue,
            isOutputNode: object["output_node"]?.boolValue ?? false,
            inputs: specs
        )
    }

    /// An input descriptor is `[type]`, `[type, options]`, or `[[choices], options]`.
    private static func parseInput(name: String, descriptor: JSONValue, isRequired: Bool) -> InputSpec {
        let parts = descriptor.arrayValue ?? []
        let typeField = parts.first
        let options = parts.count > 1 ? parts[1].objectValue : nil

        var kind: InputKind = .connection(type: "UNKNOWN")

        if let choices = typeField?.arrayValue {
            // Classic combo: the type slot *is* the option list.
            kind = .combo(choices: choices.map(\.displayText))
        } else if let typeName = typeField?.stringValue {
            switch typeName.uppercased() {
            case "INT":
                kind = .int(
                    min: options?["min"]?.doubleValue,
                    max: options?["max"]?.doubleValue,
                    step: options?["step"]?.doubleValue
                )
            case "FLOAT":
                kind = .float(
                    min: options?["min"]?.doubleValue,
                    max: options?["max"]?.doubleValue,
                    step: options?["step"]?.doubleValue
                )
            case "STRING":
                kind = .string(multiline: options?["multiline"]?.boolValue ?? false)
            case "BOOLEAN":
                kind = .boolean
            case "COMBO":
                // Newer schema keeps the choices in the options dictionary.
                let choices = (options?["options"]?.arrayValue ?? []).map(\.displayText)
                kind = .combo(choices: choices)
            default:
                kind = .connection(type: typeName)
            }
        }

        return InputSpec(
            name: name,
            kind: kind,
            isRequired: isRequired,
            defaultValue: options?["default"],
            tooltip: options?["tooltip"]?.stringValue
        )
    }

    /// Builds the whole catalogue from a `/object_info` payload.
    static func parseCatalogue(_ payload: [String: JSONValue]) -> [String: NodeSchema] {
        var result: [String: NodeSchema] = [:]
        result.reserveCapacity(payload.count)
        for (name, raw) in payload {
            if let schema = parse(name: name, raw: raw) {
                result[name] = schema
            }
        }
        return result
    }
}

// MARK: - Fallback typing

extension InputKind {
    /// When `/object_info` is unavailable (offline, or a custom node the server
    /// no longer exposes), infer a control from the value already in the graph.
    /// Editing still works; you just lose ranges and dropdown choices.
    static func inferred(from value: JSONValue, name: String) -> InputKind {
        switch value {
        case .bool:
            return .boolean
        case .int:
            return .int(min: nil, max: nil, step: 1)
        case .double:
            return .float(min: nil, max: nil, step: nil)
        case .string(let text):
            return .string(multiline: text.count > 48 || text.contains("\n"))
        default:
            return .string(multiline: false)
        }
    }
}
