import Foundation

/// Removes credentials and personal data from records.
///
/// A logger runs its redactor on every record before any destination sees it. The file
/// destination and the exporter run their own, stricter redactor before writing. A redactor:
///
/// 1. replaces `sensitive` metadata values;
/// 2. replaces values whose key contains a sensitive key name, such as `authorization`,
///    `token`, `password`, `secret` or `cookie` (case-insensitive, nested dictionaries included);
/// 3. replaces `private` values when `privateValues` is `.redact`;
/// 4. applies custom transforms;
/// 5. applies pattern rules (bearer tokens, JWTs, `password=…`) to the message, string
///    metadata, context values and error descriptions.
///
/// Redaction is a safety net, not a guarantee. Don't log secrets or personal data in messages;
/// pass them as classified metadata instead.
public struct Redactor: Sendable {
    public enum PrivateValues: Sendable, Hashable {
        /// Pass `private` values through, so live outputs can show them.
        case keep
        /// Replace `private` values.
        case redact
    }

    public static let defaultSensitiveKeys: [String] = [
        "authorization", "token", "password", "passwd", "secret", "cookie", "apikey", "api_key", "api-key",
        "credential", "privatekey", "private_key", "signature",
    ]

    public var privateValues: PrivateValues
    /// Key fragments. A key is sensitive if it contains any of them, ignoring ASCII case.
    public var sensitiveKeys: [String] {
        didSet {
            sensitiveKeyNeedles = sensitiveKeys.map(ASCIISearch.needle)
            keyCache = KeyCache()
        }
    }
    public var rules: [RedactionRule] {
        didSet { keyCache = KeyCache() }
    }
    public var replacement: String
    private var sensitiveKeyNeedles: [[UInt8]]
    /// Apps log a small, fixed set of keys, so key checks are remembered.
    private var keyCache = KeyCache()

    public init(
        privateValues: PrivateValues = .keep,
        sensitiveKeys: [String] = Redactor.defaultSensitiveKeys,
        rules: [RedactionRule] = RedactionRule.defaults,
        replacement: String = "<redacted>"
    ) {
        self.privateValues = privateValues
        self.sensitiveKeys = sensitiveKeys
        sensitiveKeyNeedles = sensitiveKeys.map(ASCIISearch.needle)
        self.rules = rules
        self.replacement = replacement
    }

    /// Sensitive keys, sensitive values and default patterns. Private values pass through.
    public static let `default` = Redactor()
    /// Like `default`, and private values are redacted too. Used for files and exports.
    public static let strict = Redactor(privateValues: .redact)
    /// Only `sensitive` values are replaced. For tests and fully local tooling.
    public static let minimal = Redactor(sensitiveKeys: [], rules: [])

    /// Returns `copy` with this redactor's settings and extra `rules` appended.
    public func adding(_ rules: [RedactionRule]) -> Redactor {
        var copy = self
        copy.rules += rules
        return copy
    }

    public func redact(_ record: LogRecord) -> LogRecord {
        // Only changed entries are written back, so a clean record shares its storage.
        var copy = record
        copy.message = redact(text: record.message)
        for (key, value) in record.metadata {
            let redacted = redact(key: key, value: value)
            if redacted != value { copy.metadata[key] = redacted }
        }
        for (key, value) in record.context {
            let redacted = isSensitive(key: key) ? replacement : redact(text: value)
            if redacted != value { copy.context[key] = redacted }
        }
        if let error = record.error { copy.error = error.mapDescriptions { redact(text: $0) } }
        return copy
    }

    public func redact(key: String, value: MetadataValue) -> MetadataValue {
        if value.privacy == .sensitive || isSensitive(key: key) {
            return MetadataValue(.string(replacement), privacy: .sensitive)
        }
        if value.privacy == .private, privateValues == .redact {
            return MetadataValue(.string(replacement), privacy: .private)
        }
        var result = value.value
        for rule in rules {
            if case .transform(let matches, let transform) = rule.kind, matches(key) { result = transform(result) }
        }
        switch result {
        case .int, .double, .bool, .null: return MetadataValue(result, privacy: value.privacy)
        default: return MetadataValue(redactNested(result), privacy: value.privacy)
        }
    }

    /// Applies the pattern rules to free text.
    public func redact(text: String) -> String {
        var result = text
        for rule in rules {
            guard case .pattern(let regex, let template, let hints) = rule.kind else { continue }
            if !hints.isEmpty, !ASCIISearch.containsAny(result, needles: hints) { continue }
            result = regex.replace(in: result, with: template)
        }
        return result
    }

    public func isSensitive(key: String) -> Bool {
        if let cached = keyCache.value(for: key) { return cached }
        let result =
            ASCIISearch.containsAny(key, needles: sensitiveKeyNeedles)
            || rules.contains { rule in
                if case .key(let matches) = rule.kind { return matches(key) }
                return false
            }
        keyCache.store(result, for: key)
        return result
    }

    private func redactNested(_ value: LogValue) -> LogValue {
        switch value {
        case .string(let string): .string(redact(text: string))
        case .array(let values): .array(values.map(redactNested))
        case .dictionary(let values):
            .dictionary(
                values.reduce(into: [:]) { result, entry in
                    result[entry.key] = isSensitive(key: entry.key) ? .string(replacement) : redactNested(entry.value)
                })
        default: value
        }
    }
}

/// A custom redaction step.
public struct RedactionRule: Sendable {
    enum Kind: Sendable {
        case key(@Sendable (String) -> Bool)
        case pattern(RegexBox, template: String, hints: [[UInt8]])
        case transform(@Sendable (String) -> Bool, @Sendable (LogValue) -> LogValue)
    }

    let kind: Kind

    /// Treats keys containing any of `fragments` (case-insensitive) as sensitive.
    public static func keys(_ fragments: [String]) -> RedactionRule {
        let needles = fragments.map(ASCIISearch.needle)
        return RedactionRule(kind: .key { ASCIISearch.containsAny($0, needles: needles) })
    }

    /// Treats keys for which `matches` returns `true` as sensitive.
    public static func key(matching matches: @escaping @Sendable (String) -> Bool) -> RedactionRule {
        RedactionRule(kind: .key(matches))
    }

    /// Replaces matches of `pattern` in messages and string values. `template` may use `$1`-style
    /// references. When `hints` is non-empty, the regex only runs on text containing one of them
    /// (ignoring ASCII case), which keeps the cost of unrelated messages low.
    public static func pattern(
        _ pattern: String, template: String = "<redacted>", hints: [String] = []
    ) throws -> RedactionRule {
        RedactionRule(kind: .pattern(try RegexBox(pattern), template: template, hints: hints.map(ASCIISearch.needle)))
    }

    /// Rewrites values of keys for which `matches` returns `true`, for example to hash or truncate them.
    public static func transform(
        keys matches: @escaping @Sendable (String) -> Bool,
        _ transform: @escaping @Sendable (LogValue) -> LogValue
    ) -> RedactionRule {
        RedactionRule(kind: .transform(matches, transform))
    }

    /// Rewrites values of `key` (exact match).
    public static func transform(
        key: String, _ transform: @escaping @Sendable (LogValue) -> LogValue
    ) -> RedactionRule {
        .transform(keys: { $0 == key }, transform)
    }

    /// `Bearer abc…` and `Basic abc…` credentials.
    public static let bearerTokens = builtIn(
        #"(?i)\b(bearer|basic)\s+[A-Za-z0-9\-._~+/]+=*"#, template: "$1 <redacted>", hints: ["bearer", "basic"])
    /// JSON Web Tokens.
    public static let jsonWebTokens = builtIn(
        #"\beyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]*"#, template: "<redacted-jwt>", hints: ["eyJ"])
    /// `password=…`, `token: …`, `api_key=…` and similar assignments.
    public static let credentialAssignments = builtIn(
        #"(?i)\b([a-z_\-]*(?:password|passwd|pwd|secret|token|api[_\-]?key))(["']?\s*[=:]\s*["']?)[^\s&"',;}]+"#,
        template: "$1$2<redacted>", hints: ["pass", "pwd", "secret", "token", "key"])
    /// Email addresses. Not in `defaults`; add it when messages may contain user input.
    public static let emailAddresses = builtIn(
        #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, template: "<redacted-email>", hints: ["@"])

    /// The rules `Redactor` uses unless told otherwise.
    public static let defaults: [RedactionRule] = [bearerTokens, jsonWebTokens, credentialAssignments]

    private static func builtIn(_ pattern: String, template: String, hints: [String]) -> RedactionRule {
        // The built-in patterns are constants covered by tests.
        // swiftlint:disable:next force_try
        try! .pattern(pattern, template: template, hints: hints)
    }
}

/// Remembers which keys are sensitive. Bounded, because keys can be dynamic.
final class KeyCache: Sendable {
    private let entries = Locked<[String: Bool]>([:])
    private static let limit = 512

    func value(for key: String) -> Bool? {
        entries.withLock { $0[key] }
    }

    func store(_ value: Bool, for key: String) {
        entries.withLock { entries in
            if entries.count >= Self.limit { entries.removeAll(keepingCapacity: true) }
            entries[key] = value
        }
    }
}

/// `NSRegularExpression` is immutable after creation and documented as thread-safe.
final class RegexBox: @unchecked Sendable {
    private let regex: NSRegularExpression

    init(_ pattern: String) throws {
        regex = try NSRegularExpression(pattern: pattern)
    }

    func replace(in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}
