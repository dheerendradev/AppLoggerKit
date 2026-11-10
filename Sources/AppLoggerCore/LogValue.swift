import Foundation

/// A JSON-compatible metadata value.
///
/// Encodes as the plain JSON value, so `.int(2)` is written as `2` and `.string("a")` as `"a"`.
public enum LogValue: Sendable, Hashable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([LogValue])
    case dictionary([String: LogValue])
    case null

    /// The string payload, or `nil` for other cases.
    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// A compact, human-readable rendering. Top-level strings are not quoted.
    public var displayString: String {
        switch self {
        case .string(let value): value
        case .int(let value): String(value)
        case .double(let value): String(value)
        case .bool(let value): String(value)
        case .null: "null"
        case .array(let values): "[" + values.map(\.nestedDisplayString).joined(separator: ", ") + "]"
        case .dictionary(let values):
            "{" + values.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.nestedDisplayString)" }
                .joined(separator: ", ") + "}"
        }
    }

    private var nestedDisplayString: String {
        if case .string(let value) = self { return "\"\(value)\"" }
        return displayString
    }

    /// Returns a copy with `transform` applied to every string, including nested ones.
    func mapStrings(_ transform: (String) -> String) -> LogValue {
        switch self {
        case .string(let value): .string(transform(value))
        case .array(let values): .array(values.map { $0.mapStrings(transform) })
        case .dictionary(let values): .dictionary(values.mapValues { $0.mapStrings(transform) })
        default: self
        }
    }
}

extension LogValue: Codable {
    public init(from decoder: any Decoder) throws {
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
        } else if let value = try? container.decode([LogValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: LogValue].self) {
            self = .dictionary(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported metadata value")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .dictionary(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

extension LogValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral
{
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(arrayLiteral elements: LogValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, LogValue)...) {
        self = .dictionary(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
    public init(nilLiteral: ()) { self = .null }
}

/// A type that can be stored as metadata.
public protocol LogValueConvertible {
    var logValue: LogValue { get }
}

extension LogValue: LogValueConvertible { public var logValue: LogValue { self } }
extension String: LogValueConvertible { public var logValue: LogValue { .string(self) } }
extension Substring: LogValueConvertible { public var logValue: LogValue { .string(String(self)) } }
extension Int: LogValueConvertible { public var logValue: LogValue { .int(self) } }
extension Int64: LogValueConvertible { public var logValue: LogValue { .int(Int(clamping: self)) } }
extension UInt: LogValueConvertible { public var logValue: LogValue { .int(Int(clamping: self)) } }
extension Double: LogValueConvertible { public var logValue: LogValue { .double(self) } }
extension Float: LogValueConvertible { public var logValue: LogValue { .double(Double(self)) } }
extension Bool: LogValueConvertible { public var logValue: LogValue { .bool(self) } }
extension UUID: LogValueConvertible { public var logValue: LogValue { .string(uuidString) } }
extension Date: LogValueConvertible { public var logValue: LogValue { .string(Timestamp.iso8601(self)) } }
extension Array: LogValueConvertible where Element: LogValueConvertible {
    public var logValue: LogValue { .array(map(\.logValue)) }
}
extension Dictionary: LogValueConvertible where Key == String, Value: LogValueConvertible {
    public var logValue: LogValue { .dictionary(mapValues(\.logValue)) }
}
extension Optional: LogValueConvertible where Wrapped: LogValueConvertible {
    public var logValue: LogValue { self?.logValue ?? .null }
}
