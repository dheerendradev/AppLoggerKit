import Foundation

/// What to strip from a URL before logging it.
public struct URLRedaction: Sendable, Hashable {
    public enum Query: Sendable, Hashable {
        /// Drop the query string.
        case remove
        /// Keep parameter names, replace every value: `?id=REDACTED`.
        case redactValues
        /// Keep values only for the listed parameter names; replace the others.
        case allow(Set<String>)
        /// Keep the query unchanged. Sensitive parameter names are still redacted.
        case keep
    }

    public var query: Query
    public var removeFragment: Bool
    /// Replaces path segments that look like identifiers (UUIDs, long numbers, long hex or
    /// base64 strings) with `:id`.
    public var redactIdentifiersInPath: Bool

    public init(query: Query = .redactValues, removeFragment: Bool = true, redactIdentifiersInPath: Bool = false) {
        self.query = query
        self.removeFragment = removeFragment
        self.redactIdentifiersInPath = redactIdentifiersInPath
    }

    /// Query values redacted, fragment removed. User and password are always removed.
    public static let `default` = URLRedaction()
    /// Query and fragment removed, identifiers in the path redacted.
    public static let strict = URLRedaction(query: .remove, redactIdentifiersInPath: true)
}

/// Sanitizes URLs for logging.
public enum SafeURL {
    /// Replaces removed values. Plain letters, so it needs no percent-encoding.
    public static let redactedValue = "REDACTED"

    /// `url` without credentials and with the parts `redaction` removes.
    public static func string(for url: URL, _ redaction: URLRedaction = .default) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            return redaction.query == .keep ? url.absoluteString : redactedValue
        }
        components.user = nil
        components.password = nil
        if redaction.removeFragment { components.fragment = nil }

        if let items = components.queryItems {
            switch redaction.query {
            case .remove:
                components.queryItems = nil
            case .redactValues:
                components.queryItems = items.map { URLQueryItem(name: $0.name, value: redactedValue) }
            case .allow(let names):
                components.queryItems = items.map { item in
                    names.contains(item.name) && !isSensitive(item.name)
                        ? item : URLQueryItem(name: item.name, value: redactedValue)
                }
            case .keep:
                if items.contains(where: { isSensitive($0.name) }) {
                    components.queryItems = items.map { item in
                        isSensitive(item.name) ? URLQueryItem(name: item.name, value: redactedValue) : item
                    }
                }
            }
        }

        if redaction.redactIdentifiersInPath {
            let segments = components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
            components.percentEncodedPath = segments.map { looksLikeIdentifier($0) ? ":id" : String($0) }
                .joined(separator: "/")
        }
        return components.string ?? redactedValue
    }

    private static func isSensitive(_ name: String) -> Bool {
        Redactor.default.isSensitive(key: name)
    }

    static func looksLikeIdentifier(_ segment: Substring) -> Bool {
        guard !segment.isEmpty else { return false }
        if UUID(uuidString: String(segment)) != nil { return true }
        if segment.count >= 4, segment.allSatisfy(\.isNumber) { return true }
        if segment.count >= 16, segment.allSatisfy({ $0.isHexDigit }) { return true }
        // Long opaque tokens: letters and digits mixed, no word-like separators.
        if segment.count >= 20, segment.contains(where: \.isNumber),
            segment.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
        {
            return true
        }
        return false
    }
}
