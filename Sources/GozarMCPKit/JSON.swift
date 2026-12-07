import CoreFoundation
import Foundation

/// A JSON value that keeps object key order, so what an agent reads is what we wrote.
public enum JSON: Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([Field])

    public struct Field: Equatable {
        public let key: String
        public let value: JSON

        public init(_ key: String, _ value: JSON) {
            self.key = key
            self.value = value
        }
    }

    public init(_ pairs: [(String, JSON)]) {
        self = .object(pairs.map { Field($0.0, $0.1) })
    }

    public static func strings(_ values: [String]) -> JSON {
        .array(values.map(JSON.string))
    }

    public subscript(key: String) -> JSON? {
        guard case .object(let fields) = self else { return nil }
        return fields.first { $0.key == key }?.value
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var doubleValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    public var string: String? { stringValue }
    public var int: Int? { intValue }
    public var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }
    public var strings: [String]? { stringArray }
    public var fields: [Field]? {
        if case .object(let fields) = self { return fields }
        return nil
    }

    public var intValue: Int? {
        if case .number(let value) = self, value.rounded() == value, abs(value) < 9e15 { return Int(value) }
        return nil
    }

    public var arrayValue: [JSON]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var stringArray: [String]? { arrayValue?.compactMap(\.stringValue) }

    public var isNull: Bool { self == .null }

    public var isTruthy: Bool {
        switch self {
        case .null: return false
        case .bool(let value): return value
        case .number(let value): return value != 0
        case .string(let value): return !value.isEmpty
        case .array(let value): return !value.isEmpty
        case .object(let value): return !value.isEmpty
        }
    }

    // MARK: - Reading

    public init(parsing text: String) throws {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
        } catch {
            throw JSONError(message: (error as NSError).userInfo["NSDebugDescription"] as? String ?? "invalid JSON")
        }
        guard let value = JSON.convert(object) else { throw JSONError(message: "unsupported JSON value") }
        self = value
    }

    private static func convert(_ object: Any) -> JSON? {
        if object is NSNull { return .null }
        let type = CFGetTypeID(object as CFTypeRef)
        if type == CFBooleanGetTypeID() { return .bool((object as? NSNumber)?.boolValue ?? false) }
        if type == CFNumberGetTypeID() { return .number((object as? NSNumber)?.doubleValue ?? 0) }
        if let text = object as? String { return .string(text) }
        if let list = object as? [Any] { return .array(list.compactMap(convert)) }
        if let map = object as? [String: Any] {
            return .object(map.keys.sorted().compactMap { key in convert(map[key] ?? NSNull()).map { Field(key, $0) } })
        }
        return nil
    }

    // MARK: - Writing

    public func rendered() -> String {
        switch self {
        case .null: return "null"
        case .bool(let value): return value ? "true" : "false"
        case .number(let value): return JSON.number(value)
        case .string(let value): return JSON.quote(value)
        case .array(let values): return "[" + values.map { $0.rendered() }.joined(separator: ",") + "]"
        case .object(let fields):
            return "{" + fields.map { JSON.quote($0.key) + ":" + $0.value.rendered() }.joined(separator: ",") + "}"
        }
    }

    private static func number(_ value: Double) -> String {
        guard value.isFinite else { return "null" }
        if value.rounded() == value, abs(value) < 9e15 { return String(Int64(value)) }
        return String(value)
    }

    private static func quote(_ text: String) -> String {
        var output = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": output += "\\\""
            case "\\": output += "\\\\"
            case "\n": output += "\\n"
            case "\r": output += "\\r"
            case "\t": output += "\\t"
            default:
                if scalar.value < 0x20 {
                    output += String(format: "\\u%04x", scalar.value)
                } else {
                    output.unicodeScalars.append(scalar)
                }
            }
        }
        return output + "\""
    }

    /// Objects compare by content, not by key order: two documents with the same fields are equal.
    public static func == (lhs: JSON, rhs: JSON) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null):
            return true
        case (.bool(let left), .bool(let right)):
            return left == right
        case (.number(let left), .number(let right)):
            return left == right
        case (.string(let left), .string(let right)):
            return left == right
        case (.array(let left), .array(let right)):
            return left == right
        case (.object(let left), .object(let right)):
            guard left.count == right.count else { return false }
            var fields: [String: JSON] = [:]
            for field in left { fields[field.key] = field.value }
            for field in right {
                guard let value = fields[field.key], value == field.value else { return false }
            }
            return true
        default:
            return false
        }
    }

    public struct JSONError: Error, Equatable {
        public let message: String
        public init(message: String) { self.message = message }
    }
}
