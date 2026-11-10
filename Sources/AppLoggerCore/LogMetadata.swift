import Foundation

/// How a metadata value may be shown and stored.
///
/// | Class | Live outputs (console, OSLog) | Files and exports |
/// |---|---|---|
/// | `public` | shown | stored |
/// | `private` | shown in the console; marked `.private` in OSLog | redacted by default |
/// | `sensitive` | redacted | redacted |
///
/// `sensitive` values are replaced before any destination sees them. See `Docs/Privacy.md`.
public enum LogPrivacy: String, Sendable, Codable, CaseIterable, Comparable {
    case `public`
    case `private`
    case sensitive

    private var rank: Int {
        switch self {
        case .public: 0
        case .private: 1
        case .sensitive: 2
        }
    }

    public static func < (lhs: LogPrivacy, rhs: LogPrivacy) -> Bool { lhs.rank < rhs.rank }
}

/// A metadata value with its privacy class.
///
/// Literals are `public`: `["attempt": 2, "feature": "profile"]`. Runtime values must state
/// their class, so interpolating user data into a literal doesn't compile:
///
/// ```swift
/// logger.info("Signed in", metadata: [
///     "method": "password",          // public literal
///     "userID": .private(user.id),   // shown live, redacted from files
///     "token": .sensitive(token),    // never leaves the call site
///     "endpoint": .url(request.url!) // query values and credentials stripped
/// ])
/// ```
public struct MetadataValue: Sendable, Hashable {
    public var value: LogValue
    public var privacy: LogPrivacy

    public init(_ value: LogValue, privacy: LogPrivacy = .public) {
        self.value = value
        self.privacy = privacy
    }

    /// A value that's safe to show and store anywhere.
    public static func `public`(_ value: some LogValueConvertible) -> MetadataValue {
        MetadataValue(value.logValue, privacy: .public)
    }

    /// Personal or account data: shown in live outputs, redacted from files and exports by default.
    public static func `private`(_ value: some LogValueConvertible) -> MetadataValue {
        MetadataValue(value.logValue, privacy: .private)
    }

    /// Credentials and secrets: redacted before any destination sees the record.
    public static func sensitive(_ value: some LogValueConvertible) -> MetadataValue {
        MetadataValue(value.logValue, privacy: .sensitive)
    }

    /// A URL sanitized with `redaction`, stored as a public string.
    public static func url(_ url: URL, _ redaction: URLRedaction = .default) -> MetadataValue {
        MetadataValue(.string(SafeURL.string(for: url, redaction)), privacy: .public)
    }
}

extension MetadataValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByBooleanLiteral
{
    public init(stringLiteral value: String) { self.init(.string(value)) }
    public init(integerLiteral value: Int) { self.init(.int(value)) }
    public init(floatLiteral value: Double) { self.init(.double(value)) }
    public init(booleanLiteral value: Bool) { self.init(.bool(value)) }
}

/// Key-value metadata attached to a record.
public typealias LogMetadata = [String: MetadataValue]
