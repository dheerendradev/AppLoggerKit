import Foundation

/// Minimum levels, globally and per category.
public struct LevelPolicy: Sendable, Hashable {
    public var minimum: LogLevel
    /// Overrides for individual categories. An override may be lower or higher than `minimum`.
    public var categories: [String: LogLevel]

    public init(minimum: LogLevel = .info, categories: [String: LogLevel] = [:]) {
        self.minimum = minimum
        self.categories = categories
    }

    public func threshold(for category: String) -> LogLevel { categories[category] ?? minimum }

    /// The lowest level any category accepts.
    public var lowest: LogLevel { categories.values.reduce(minimum, min) }
}

/// A destination error reported to `LoggerConfiguration.onDestinationError`.
public struct DestinationFailure: Sendable, Hashable {
    public var destinationID: String
    public var message: String
    public var date: Date
}

/// Everything an `AppLogger` needs, set once at launch.
public struct LoggerConfiguration: Sendable {
    public enum Environment: String, Sendable, CaseIterable {
        case development, staging, production
    }

    /// Reverse-DNS identifier used for OSLog and stored in every record, such as `"com.example.myapp"`.
    public var subsystem: String
    /// Category for calls that don't pass one.
    public var defaultCategory: String
    public var levels: LevelPolicy
    public var destinations: [any LogDestination]
    /// Runs on every record before any destination sees it.
    public var redactor: Redactor
    /// Records waiting for queued destinations. When full, new records are dropped and counted
    /// in `AppLogger.diagnostics()` rather than blocking the caller.
    public var queueCapacity: Int
    /// When `false`, every call returns immediately without evaluating its message.
    public var isEnabled: Bool
    /// Called on the logger's background task when a destination throws.
    public var onDestinationError: (@Sendable (DestinationFailure) -> Void)?

    public init(
        subsystem: String,
        defaultCategory: String = "default",
        minimumLevel: LogLevel = .info,
        categoryLevels: [String: LogLevel] = [:],
        destinations: [any LogDestination] = [],
        redactor: Redactor = .default,
        queueCapacity: Int = 10_000,
        isEnabled: Bool = true,
        onDestinationError: (@Sendable (DestinationFailure) -> Void)? = nil
    ) {
        self.subsystem = subsystem
        self.defaultCategory = defaultCategory
        self.levels = LevelPolicy(minimum: minimumLevel, categories: categoryLevels)
        self.destinations = destinations
        self.redactor = redactor
        self.queueCapacity = max(1, queueCapacity)
        self.isEnabled = isEnabled
        self.onDestinationError = onDestinationError
    }

    /// Defaults for each environment. Destinations are always chosen by the host app.
    ///
    /// | | Minimum level | Private values |
    /// |---|---|---|
    /// | development | `trace` | kept for live outputs |
    /// | staging | `debug` | kept for live outputs |
    /// | production | `info` | redacted everywhere |
    ///
    /// Files and exports redact private values in every environment unless configured otherwise.
    public static func preset(
        _ environment: Environment, subsystem: String, destinations: [any LogDestination]
    ) -> LoggerConfiguration {
        switch environment {
        case .development:
            LoggerConfiguration(subsystem: subsystem, minimumLevel: .trace, destinations: destinations)
        case .staging:
            LoggerConfiguration(subsystem: subsystem, minimumLevel: .debug, destinations: destinations)
        case .production:
            LoggerConfiguration(
                subsystem: subsystem, minimumLevel: .info, destinations: destinations, redactor: .strict)
        }
    }

    /// A configuration that logs nothing.
    public static func disabled(subsystem: String = "disabled") -> LoggerConfiguration {
        LoggerConfiguration(subsystem: subsystem, isEnabled: false)
    }
}
