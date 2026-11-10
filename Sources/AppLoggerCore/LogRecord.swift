import Foundation

/// Where a log call was made.
public struct SourceLocation: Sendable, Hashable, Codable {
    /// `#fileID`, such as `"MyApp/ProfileService.swift"`. Never an absolute path.
    public var file: String
    public var function: String
    public var line: Int

    public init(file: String, function: String, line: Int) {
        self.file = file
        self.function = function
        self.line = line
    }
}

/// One structured log entry, as delivered to destinations and stored in files.
///
/// The JSON form is versioned by `schema`; see `Docs/FileFormat.md`. Metadata values are written
/// as plain JSON, and the privacy class of each non-public key is kept in a separate `privacy`
/// object, so files stay readable with ordinary JSON tools.
public struct LogRecord: Sendable, Hashable, Identifiable {
    /// The schema version this build writes.
    public static let schemaVersion = 1

    public var schema: Int
    public var id: UUID
    /// Stored with millisecond precision.
    public var timestamp: Date
    /// Increases by one for every record a logger dispatches; destinations see records in this order.
    public var sequence: UInt64
    public var level: LogLevel
    public var message: String
    public var subsystem: String
    public var category: String
    public var source: SourceLocation
    public var metadata: LogMetadata
    /// Operation context (request, session and correlation identifiers) from `LogContext`.
    public var context: [String: String]
    public var error: LogErrorInfo?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        sequence: UInt64 = 0,
        level: LogLevel,
        message: String,
        subsystem: String,
        category: String,
        source: SourceLocation = SourceLocation(file: "", function: "", line: 0),
        metadata: LogMetadata = [:],
        context: [String: String] = [:],
        error: LogErrorInfo? = nil,
        schema: Int = LogRecord.schemaVersion
    ) {
        self.schema = schema
        self.id = id
        self.timestamp = Timestamp.truncated(timestamp)
        self.sequence = sequence
        self.level = level
        self.message = message
        self.subsystem = subsystem
        self.category = category
        self.source = source
        self.metadata = metadata
        self.context = context
        self.error = error
    }

    /// The correlation identifier from `context`, if any.
    public var correlationID: String? { context[LogContext.correlationIDKey] }
}

extension LogRecord: Codable {
    private enum CodingKeys: String, CodingKey {
        case schema, id, timestamp, sequence, level, subsystem, category, message, source, metadata, privacy,
            context, error
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Newer schemas are read best-effort: unknown keys are ignored, missing required keys throw.
        schema = try container.decode(Int.self, forKey: .schema)
        id = try container.decode(UUID.self, forKey: .id)
        let rawTimestamp = try container.decode(String.self, forKey: .timestamp)
        guard let timestamp = Timestamp.parseISO8601(rawTimestamp) else {
            throw DecodingError.dataCorruptedError(
                forKey: .timestamp, in: container, debugDescription: "Invalid timestamp \"\(rawTimestamp)\"")
        }
        self.timestamp = timestamp
        sequence = try container.decodeIfPresent(UInt64.self, forKey: .sequence) ?? 0
        level = try container.decode(LogLevel.self, forKey: .level)
        subsystem = try container.decodeIfPresent(String.self, forKey: .subsystem) ?? ""
        category = try container.decodeIfPresent(String.self, forKey: .category) ?? ""
        message = try container.decode(String.self, forKey: .message)
        source =
            try container.decodeIfPresent(SourceLocation.self, forKey: .source)
            ?? SourceLocation(file: "", function: "", line: 0)
        let values = try container.decodeIfPresent([String: LogValue].self, forKey: .metadata) ?? [:]
        let privacy = try container.decodeIfPresent([String: LogPrivacy].self, forKey: .privacy) ?? [:]
        metadata = values.reduce(into: [:]) { result, entry in
            result[entry.key] = MetadataValue(entry.value, privacy: privacy[entry.key] ?? .public)
        }
        context = try container.decodeIfPresent([String: String].self, forKey: .context) ?? [:]
        error = try container.decodeIfPresent(LogErrorInfo.self, forKey: .error)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schema, forKey: .schema)
        try container.encode(id, forKey: .id)
        try container.encode(Timestamp.iso8601(timestamp), forKey: .timestamp)
        try container.encode(sequence, forKey: .sequence)
        try container.encode(level, forKey: .level)
        try container.encode(subsystem, forKey: .subsystem)
        try container.encode(category, forKey: .category)
        try container.encode(message, forKey: .message)
        try container.encode(source, forKey: .source)
        if !metadata.isEmpty {
            try container.encode(metadata.mapValues(\.value), forKey: .metadata)
            let privacy = metadata.compactMapValues { $0.privacy == .public ? nil : $0.privacy }
            if !privacy.isEmpty { try container.encode(privacy, forKey: .privacy) }
        }
        if !context.isEmpty { try container.encode(context, forKey: .context) }
        try container.encodeIfPresent(error, forKey: .error)
    }
}
