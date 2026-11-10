import Foundation

/// A filter for log records, used by readers, exporters and viewers.
///
/// Every set criterion must match. Empty sets and `nil` values match everything.
public struct LogQuery: Sendable, Hashable {
    public var minimumLevel: LogLevel?
    /// Exact levels to include, applied together with `minimumLevel`.
    public var levels: Set<LogLevel>
    public var since: Date?
    public var until: Date?
    /// When non-empty, only these categories.
    public var includeCategories: Set<String>
    public var excludeCategories: Set<String>
    public var subsystems: Set<String>
    /// Case-insensitive text searched in the message, category, metadata values, context values
    /// and error description.
    public var text: String?
    /// Metadata keys whose rendered value must equal the given string.
    public var metadata: [String: String]
    /// Context keys whose value must equal the given string, such as a correlation ID.
    public var context: [String: String]

    public init(
        minimumLevel: LogLevel? = nil,
        levels: Set<LogLevel> = [],
        since: Date? = nil,
        until: Date? = nil,
        includeCategories: Set<String> = [],
        excludeCategories: Set<String> = [],
        subsystems: Set<String> = [],
        text: String? = nil,
        metadata: [String: String] = [:],
        context: [String: String] = [:]
    ) {
        self.minimumLevel = minimumLevel
        self.levels = levels
        self.since = since
        self.until = until
        self.includeCategories = includeCategories
        self.excludeCategories = excludeCategories
        self.subsystems = subsystems
        self.text = text
        self.metadata = metadata
        self.context = context
    }

    public static let all = LogQuery()

    /// Records carrying `id` as their correlation identifier.
    public static func correlationID(_ id: String) -> LogQuery {
        LogQuery(context: [LogContext.correlationIDKey: id])
    }

    public func matches(_ record: LogRecord) -> Bool {
        if let minimumLevel, record.level < minimumLevel { return false }
        if !levels.isEmpty, !levels.contains(record.level) { return false }
        if let since, record.timestamp < since { return false }
        if let until, record.timestamp > until { return false }
        if !includeCategories.isEmpty, !includeCategories.contains(record.category) { return false }
        if excludeCategories.contains(record.category) { return false }
        if !subsystems.isEmpty, !subsystems.contains(record.subsystem) { return false }
        for (key, expected) in metadata where record.metadata[key]?.value.displayString != expected { return false }
        for (key, expected) in context where record.context[key] != expected { return false }
        if let text, !text.isEmpty, !Self.contains(text, in: record) { return false }
        return true
    }

    /// Whether records from `start...end` could match the date criteria.
    public func overlaps(start: Date, end: Date) -> Bool {
        if let since, end < since { return false }
        if let until, start > until { return false }
        return true
    }

    private static func contains(_ text: String, in record: LogRecord) -> Bool {
        func found(_ haystack: String) -> Bool { haystack.range(of: text, options: .caseInsensitive) != nil }
        return found(record.message) || found(record.category)
            || record.metadata.values.contains { found($0.value.displayString) }
            || record.context.values.contains(where: found)
            || (record.error.map { found($0.description) } ?? false)
    }
}
