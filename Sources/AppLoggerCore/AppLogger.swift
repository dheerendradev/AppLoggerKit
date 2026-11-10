import Foundation

/// The logging API used throughout an app.
///
/// `AppLogger` is a small `Sendable` value. Copies share the same destinations, levels and
/// queue, so create one at launch and pass it to the features that need it, or derive scoped
/// loggers with `scoped(category:metadata:)`.
///
/// ```swift
/// let logger = AppLogger(configuration: .init(
///     subsystem: "com.example.myapp",
///     minimumLevel: .debug,
///     destinations: [OSLogDestination(), FileLogDestination(configuration: .default)]
/// ))
///
/// logger.info("Application launched", category: "lifecycle")
/// logger.error("Unable to load profile", metadata: ["feature": "profile", "attempt": 2], error: error)
/// ```
///
/// **Cost when disabled.** Messages and metadata are autoclosures: below the active level they
/// are never evaluated, and the call costs a lock and a comparison.
///
/// **Threading.** Every method can be called from any thread or actor. Log calls never block on
/// I/O; queued destinations run on a background task. See `Docs/Architecture.md` for ordering
/// and flush guarantees.
public struct AppLogger: Sendable {
    let core: LoggerCore
    /// The category used when a call doesn't pass one.
    public let category: String
    /// Metadata added to every record from this logger. Call-site metadata wins on key clashes.
    public let metadata: LogMetadata

    public init(configuration: LoggerConfiguration) {
        core = LoggerCore(configuration: configuration)
        category = configuration.defaultCategory
        metadata = [:]
    }

    private init(core: LoggerCore, category: String, metadata: LogMetadata) {
        self.core = core
        self.category = category
        self.metadata = metadata
    }

    /// A logger that does nothing. Useful as a default in dependency injection and previews.
    public static let disabled = AppLogger(configuration: .disabled())

    public var subsystem: String { core.subsystem }

    /// A logger sharing this one's destinations, with a different default category and extra metadata.
    public func scoped(category: String, metadata: LogMetadata = [:]) -> AppLogger {
        AppLogger(core: core, category: category, metadata: self.metadata.merging(metadata) { _, new in new })
    }

    /// A logger that adds `metadata` to every record.
    public func with(metadata: LogMetadata) -> AppLogger {
        scoped(category: category, metadata: metadata)
    }

    // MARK: Levels

    /// The current level policy, shared by all copies of this logger.
    public var levels: LevelPolicy { core.levelPolicy }

    /// Changes levels at runtime, for example from a debug menu. Takes effect for the next call.
    public func updateLevels(_ body: (inout LevelPolicy) -> Void) {
        core.updateLevels(body)
    }

    /// Whether a record at `level` would be dispatched. Use it to guard expensive preparation.
    public func isEnabled(_ level: LogLevel, category: String? = nil) -> Bool {
        core.accepts(level, category: category ?? self.category)
    }

    // MARK: Logging

    public func log(
        _ level: LogLevel,
        _ message: @autoclosure () -> String,
        category: String? = nil,
        metadata: @autoclosure () -> LogMetadata = [:],
        error: (any Error)? = nil,
        file: String = #fileID,
        function: String = #function,
        line: Int = #line
    ) {
        let category = category ?? self.category
        guard core.accepts(level, category: category) else { return }
        let callMetadata = metadata()
        let record = LogRecord(
            level: level,
            message: message(),
            subsystem: core.subsystem,
            category: category,
            source: SourceLocation(file: file, function: function, line: line),
            metadata: callMetadata.isEmpty ? self.metadata : self.metadata.merging(callMetadata) { _, new in new },
            context: LogContext.current,
            error: error.map { LogErrorInfo($0) })
        core.dispatch(core.redactor.redact(record))
    }

    public func trace(
        _ message: @autoclosure () -> String, category: String? = nil,
        metadata: @autoclosure () -> LogMetadata = [:], error: (any Error)? = nil,
        file: String = #fileID, function: String = #function, line: Int = #line
    ) {
        log(.trace, message(), category: category, metadata: metadata(), error: error,
            file: file, function: function, line: line)
    }

    public func debug(
        _ message: @autoclosure () -> String, category: String? = nil,
        metadata: @autoclosure () -> LogMetadata = [:], error: (any Error)? = nil,
        file: String = #fileID, function: String = #function, line: Int = #line
    ) {
        log(.debug, message(), category: category, metadata: metadata(), error: error,
            file: file, function: function, line: line)
    }

    public func info(
        _ message: @autoclosure () -> String, category: String? = nil,
        metadata: @autoclosure () -> LogMetadata = [:], error: (any Error)? = nil,
        file: String = #fileID, function: String = #function, line: Int = #line
    ) {
        log(.info, message(), category: category, metadata: metadata(), error: error,
            file: file, function: function, line: line)
    }

    public func notice(
        _ message: @autoclosure () -> String, category: String? = nil,
        metadata: @autoclosure () -> LogMetadata = [:], error: (any Error)? = nil,
        file: String = #fileID, function: String = #function, line: Int = #line
    ) {
        log(.notice, message(), category: category, metadata: metadata(), error: error,
            file: file, function: function, line: line)
    }

    public func warning(
        _ message: @autoclosure () -> String, category: String? = nil,
        metadata: @autoclosure () -> LogMetadata = [:], error: (any Error)? = nil,
        file: String = #fileID, function: String = #function, line: Int = #line
    ) {
        log(.warning, message(), category: category, metadata: metadata(), error: error,
            file: file, function: function, line: line)
    }

    public func error(
        _ message: @autoclosure () -> String, category: String? = nil,
        metadata: @autoclosure () -> LogMetadata = [:], error: (any Error)? = nil,
        file: String = #fileID, function: String = #function, line: Int = #line
    ) {
        log(.error, message(), category: category, metadata: metadata(), error: error,
            file: file, function: function, line: line)
    }

    public func critical(
        _ message: @autoclosure () -> String, category: String? = nil,
        metadata: @autoclosure () -> LogMetadata = [:], error: (any Error)? = nil,
        file: String = #fileID, function: String = #function, line: Int = #line
    ) {
        log(.critical, message(), category: category, metadata: metadata(), error: error,
            file: file, function: function, line: line)
    }

    // MARK: Lifecycle

    /// Waits until every record logged before this call has been written by every destination,
    /// then flushes their buffers. Call it before exporting, and from
    /// `applicationDidEnterBackground` / `scenePhase == .background`.
    public func flush() async {
        await core.flush()
    }

    /// Flushes, then stops the queue. Later calls to queued destinations are dropped.
    public func shutdown() async {
        await core.shutdown()
    }

    public func diagnostics() -> LoggerDiagnostics {
        core.diagnostics
    }
}
