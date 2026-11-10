import Foundation

/// An error whose logged description is stable and free of personal data.
///
/// Conform your error types to control exactly what reaches the logs. Without it, AppLoggerKit
/// uses `LocalizedError.errorDescription` or `String(describing:)`, which may change between OS
/// versions and can contain user input.
public protocol LoggableError: Error {
    /// A stable, non-sensitive description such as `"profile.decodeFailed"`.
    var logDescription: String { get }
}

/// A serializable snapshot of an `Error`.
public struct LogErrorInfo: Sendable, Hashable, Codable {
    /// The Swift type name, such as `"DecodingError"`.
    public var type: String
    public var description: String
    public var domain: String
    public var code: Int
    /// Underlying errors from `NSUnderlyingErrorKey`, nearest first.
    public var underlying: [LogErrorInfo]

    public init(type: String, description: String, domain: String, code: Int, underlying: [LogErrorInfo] = []) {
        self.type = type
        self.description = description
        self.domain = domain
        self.code = code
        self.underlying = underlying
    }

    /// Captures `error` and up to `depth` levels of underlying errors.
    public init(_ error: any Error, depth: Int = 3) {
        let nsError = error as NSError
        let description: String
        if let loggable = error as? any LoggableError {
            description = loggable.logDescription
        } else if let localized = (error as? any LocalizedError)?.errorDescription {
            description = localized
        } else if Swift.type(of: error) is NSError.Type {
            description = nsError.localizedDescription
        } else {
            description = String(describing: error)
        }
        var underlying: [LogErrorInfo] = []
        if depth > 0, let inner = nsError.userInfo[NSUnderlyingErrorKey] as? any Error {
            underlying = [LogErrorInfo(inner, depth: depth - 1)]
        }
        self.init(
            type: String(reflecting: Swift.type(of: error)),
            description: description,
            domain: nsError.domain,
            code: nsError.code,
            underlying: underlying)
    }

    private enum CodingKeys: String, CodingKey { case type, description, domain, code, underlying }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        description = try container.decode(String.self, forKey: .description)
        domain = try container.decodeIfPresent(String.self, forKey: .domain) ?? ""
        code = try container.decodeIfPresent(Int.self, forKey: .code) ?? 0
        underlying = try container.decodeIfPresent([LogErrorInfo].self, forKey: .underlying) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try container.encode(description, forKey: .description)
        try container.encode(domain, forKey: .domain)
        try container.encode(code, forKey: .code)
        if !underlying.isEmpty { try container.encode(underlying, forKey: .underlying) }
    }

    func mapDescriptions(_ transform: (String) -> String) -> LogErrorInfo {
        var copy = self
        copy.description = transform(description)
        copy.underlying = underlying.map { $0.mapDescriptions(transform) }
        return copy
    }
}
