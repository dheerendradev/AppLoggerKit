import Foundation

/// Renders records as single lines of text, for the console and plain-text exports.
///
/// ```
/// 09:15:02.123 INFO  [lifecycle] Application launched {build: 42} (correlationID=7F3A…)
/// ```
public struct TextLogFormatter: Sendable {
    public struct Options: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let timestamp = Options(rawValue: 1 << 0)
        public static let level = Options(rawValue: 1 << 1)
        public static let subsystem = Options(rawValue: 1 << 2)
        public static let category = Options(rawValue: 1 << 3)
        public static let source = Options(rawValue: 1 << 4)
        public static let metadata = Options(rawValue: 1 << 5)
        public static let context = Options(rawValue: 1 << 6)
        public static let error = Options(rawValue: 1 << 7)

        public static let standard: Options = [.timestamp, .level, .category, .metadata, .context, .error]
        public static let all: Options = [.standard, .subsystem, .source]
    }

    public enum TimestampStyle: Sendable, Hashable {
        /// `09:15:02.123` in the formatter's time zone.
        case time
        /// `2026-11-10T09:15:02.123Z`
        case iso8601
    }

    public var options: Options
    public var timestampStyle: TimestampStyle
    public var timeZone: TimeZone

    public init(options: Options = .standard, timestampStyle: TimestampStyle = .time, timeZone: TimeZone = .current) {
        self.options = options
        self.timestampStyle = timestampStyle
        self.timeZone = timeZone
    }

    public func format(_ record: LogRecord) -> String {
        var parts: [String] = []
        if options.contains(.timestamp) {
            parts.append(
                timestampStyle == .time
                    ? Timestamp.time(record.timestamp, timeZone: timeZone) : Timestamp.iso8601(record.timestamp))
        }
        if options.contains(.level) { parts.append(record.level.label) }
        switch (options.contains(.subsystem), options.contains(.category)) {
        case (true, true): parts.append("[\(record.subsystem):\(record.category)]")
        case (true, false): parts.append("[\(record.subsystem)]")
        case (false, true): parts.append("[\(record.category)]")
        case (false, false): break
        }
        parts.append(record.message)
        if options.contains(.metadata), !record.metadata.isEmpty {
            parts.append(LogValue.dictionary(record.metadata.mapValues(\.value)).displayString)
        }
        if options.contains(.context), !record.context.isEmpty {
            parts.append(
                "(" + record.context.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
                    .joined(separator: ", ") + ")")
        }
        if options.contains(.error), let error = record.error {
            parts.append("error: \(error.type)(\(error.domain) \(error.code)): \(error.description)")
        }
        if options.contains(.source), !record.source.file.isEmpty {
            parts.append("@ \(record.source.file):\(record.source.line) \(record.source.function)")
        }
        return parts.joined(separator: " ")
    }
}
