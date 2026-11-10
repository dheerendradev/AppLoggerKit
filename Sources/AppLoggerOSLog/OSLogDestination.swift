import AppLoggerCore
import os

/// Sends records to Apple's unified logging system through `os.Logger`.
///
/// Records appear in Console.app and in `log stream`/`log collect` output, filterable by
/// subsystem and category. The destination is immediate: it's called on the logging thread,
/// so the last records before a crash are not lost in a queue.
///
/// **Privacy.** OSLog has its own privacy annotations, separate from AppLoggerKit's redaction:
/// - the record has already passed the logger's `Redactor`, so sensitive values are gone;
/// - the message is annotated with `messagePrivacy` (default `.public`, because it was redacted);
/// - public metadata is annotated `.public`, private metadata `.private`. Unified logging shows
///   private values as `<private>` unless a debugger is attached or a logging profile enables them.
///
/// See `Docs/Privacy.md`.
public struct OSLogDestination: ImmediateLogDestination {
    public enum MessagePrivacy: Sendable, Hashable {
        case `public`
        case `private`
    }

    public let id: String
    public let minimumLevel: LogLevel
    /// Overrides the record's subsystem when set.
    public var subsystem: String?
    public var messagePrivacy: MessagePrivacy
    public var includeMetadata: Bool
    private let loggers = LoggerCache()

    public init(
        id: String = "oslog",
        minimumLevel: LogLevel = .trace,
        subsystem: String? = nil,
        messagePrivacy: MessagePrivacy = .public,
        includeMetadata: Bool = true
    ) {
        self.id = id
        self.minimumLevel = minimumLevel
        self.subsystem = subsystem
        self.messagePrivacy = messagePrivacy
        self.includeMetadata = includeMetadata
    }

    /// The `OSLogType` used for each level.
    ///
    /// | AppLoggerKit | OSLogType |
    /// |---|---|
    /// | trace, debug | `.debug` |
    /// | info | `.info` |
    /// | notice | `.default` |
    /// | warning, error | `.error` (as `Logger.warning` does) |
    /// | critical | `.fault` |
    public static func osLogType(for level: LogLevel) -> OSLogType {
        switch level {
        case .trace, .debug: .debug
        case .info: .info
        case .notice: .default
        case .warning, .error: .error
        case .critical: .fault
        }
    }

    public func writeImmediately(_ record: LogRecord) {
        let logger = loggers.logger(subsystem: subsystem ?? record.subsystem, category: record.category)
        let (publicPart, privatePart) = includeMetadata ? Self.renderMetadata(of: record) : ("", "")
        let type = Self.osLogType(for: record.level)
        // An empty `.private` argument still renders as "<private>", so it's only added when present.
        switch (messagePrivacy, privatePart.isEmpty) {
        case (.public, true):
            logger.log(level: type, "\(record.message, privacy: .public)\(publicPart, privacy: .public)")
        case (.public, false):
            logger.log(
                level: type,
                "\(record.message, privacy: .public)\(publicPart, privacy: .public)\(privatePart, privacy: .private)")
        case (.private, true):
            logger.log(level: type, "\(record.message, privacy: .private)\(publicPart, privacy: .public)")
        case (.private, false):
            logger.log(
                level: type,
                "\(record.message, privacy: .private)\(publicPart, privacy: .public)\(privatePart, privacy: .private)")
        }
    }

    /// Public metadata, context and error in one string; private metadata in another.
    static func renderMetadata(of record: LogRecord) -> (public: String, private: String) {
        var publicValues: [String: LogValue] = [:]
        var privateValues: [String: LogValue] = [:]
        for (key, value) in record.metadata {
            if value.privacy == .public { publicValues[key] = value.value } else { privateValues[key] = value.value }
        }
        var publicPart = ""
        if !publicValues.isEmpty { publicPart += " " + LogValue.dictionary(publicValues).displayString }
        if !record.context.isEmpty {
            publicPart += " (" + record.context.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
                .joined(separator: ", ") + ")"
        }
        if let error = record.error {
            publicPart += " error: \(error.type)(\(error.domain) \(error.code)): \(error.description)"
        }
        let privatePart = privateValues.isEmpty ? "" : " " + LogValue.dictionary(privateValues).displayString
        return (publicPart, privatePart)
    }
}

/// `os.Logger` values are cheap, but caching avoids re-creating one per record.
private final class LoggerCache: Sendable {
    private let loggers = Locked<[String: Logger]>([:])

    func logger(subsystem: String, category: String) -> Logger {
        let key = subsystem + "\u{1F}" + category
        return loggers.withLock { cache in
            if let logger = cache[key] { return logger }
            let logger = Logger(subsystem: subsystem, category: category)
            cache[key] = logger
            return logger
        }
    }
}
