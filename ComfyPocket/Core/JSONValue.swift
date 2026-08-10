import Foundation

/// A lossless representation of any JSON value.
///
/// ComfyUI's API-format workflow is a free-form graph: node inputs can hold
/// strings, numbers, booleans, or `[nodeID, slot]` link arrays, and custom
/// nodes invent their own shapes. Round-tripping through this enum lets us
/// edit the handful of values we understand while handing everything else
/// back to the server byte-for-byte.
enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Value is not representable as JSON"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

// MARK: - Accessors

extension JSONValue {
    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var intValue: Int? {
        switch self {
        case .int(let value): return value
        case .double(let value): return Int(exactly: value.rounded())
        case .string(let value): return Int(value)
        case .bool(let value): return value ? 1 : 0
        default: return nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .int(let value): return Double(value)
        case .double(let value): return value
        case .string(let value): return Double(value)
        default: return nil
        }
    }

    var boolValue: Bool? {
        switch self {
        case .bool(let value): return value
        case .int(let value): return value != 0
        case .string(let value): return ["true", "1", "yes"].contains(value.lowercased())
        default: return nil
        }
    }

    var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    /// Follows a chain of object keys, e.g. `value["status", "exec_info"]`.
    subscript(path: String...) -> JSONValue? {
        var current: JSONValue? = self
        for key in path {
            current = current?.objectValue?[key]
        }
        return current
    }

    /// A short, human-readable rendering used in list rows and logs.
    var displayText: String {
        switch self {
        case .null: return "—"
        case .bool(let value): return value ? "On" : "Off"
        case .int(let value): return String(value)
        case .double(let value): return value.formattedCompact
        case .string(let value): return value
        case .array(let value): return "[\(value.count) items]"
        case .object(let value): return "{\(value.count) keys}"
        }
    }
}

extension Double {
    /// Trims trailing zeroes so `7.0` reads as "7" and `7.25` stays "7.25".
    var formattedCompact: String {
        if self == rounded(), abs(self) < 1e15 {
            return String(Int(self))
        }
        return String(format: "%g", self)
    }
}
