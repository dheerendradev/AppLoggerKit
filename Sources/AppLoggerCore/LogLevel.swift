/// Severity of a log record, from most verbose to most severe.
///
/// Levels are ordered, so `level >= .warning` reads naturally. They encode as lowercase names
/// (`"trace"`, `"critical"`); decoding also accepts the aliases `"verbose"` and `"fault"`.
public enum LogLevel: Int, Sendable, CaseIterable, Comparable, CustomStringConvertible {
    /// Very detailed tracing, also known as verbose.
    case trace = 0
    case debug
    case info
    /// Normal but significant events.
    case notice
    case warning
    case error
    /// Unrecoverable conditions, also known as fault.
    case critical

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Lowercase name used in files and configuration, such as `"warning"`.
    public var name: String {
        switch self {
        case .trace: "trace"
        case .debug: "debug"
        case .info: "info"
        case .notice: "notice"
        case .warning: "warning"
        case .error: "error"
        case .critical: "critical"
        }
    }

    /// Fixed-width uppercase label for text output, such as `"WARN "`.
    public var label: String {
        switch self {
        case .trace: "TRACE"
        case .debug: "DEBUG"
        case .info: "INFO "
        case .notice: "NOTE "
        case .warning: "WARN "
        case .error: "ERROR"
        case .critical: "CRIT "
        }
    }

    public var description: String { name }

    /// Parses a level name, case-insensitively, including the aliases `verbose` and `fault`.
    public init?(name: String) {
        switch name.lowercased() {
        case "trace", "verbose": self = .trace
        case "debug": self = .debug
        case "info": self = .info
        case "notice": self = .notice
        case "warning", "warn": self = .warning
        case "error": self = .error
        case "critical", "fault": self = .critical
        default: return nil
        }
    }
}

extension LogLevel: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let name = try container.decode(String.self)
        guard let level = LogLevel(name: name) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown log level \"\(name)\"")
        }
        self = level
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(name)
    }
}
