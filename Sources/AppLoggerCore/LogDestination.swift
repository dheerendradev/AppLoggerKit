/// An output for log records.
///
/// A logger delivers records to its destinations from one background task, in `sequence`
/// order, after the record has passed the logger's level and redaction. Conform your own types
/// for app-specific sinks:
///
/// ```swift
/// struct BreadcrumbDestination: LogDestination {
///     let id = "breadcrumbs"
///     let minimumLevel = LogLevel.notice
///     func write(_ record: LogRecord) async throws { await Breadcrumbs.shared.add(record.message) }
/// }
/// ```
///
/// A thrown error is caught, counted in `AppLogger.diagnostics()` and passed to
/// `LoggerConfiguration.onDestinationError`. It never reaches the call site, and other
/// destinations still receive the record. Destinations must not trap.
public protocol LogDestination: Sendable {
    /// A name for diagnostics. Destinations of one logger should have distinct ids.
    var id: String { get }
    /// Records below this level are not delivered.
    var minimumLevel: LogLevel { get }
    func write(_ record: LogRecord) async throws
    /// Persists anything buffered. Called by `AppLogger.flush()`.
    func flush() async throws
}

extension LogDestination {
    public var minimumLevel: LogLevel { .trace }
    public func flush() async throws {}
}

/// A destination that's cheap and thread-safe enough to be called on the logging thread.
///
/// The logger calls `writeImmediately(_:)` synchronously from the log call, instead of queueing
/// the record. Use it for outputs that must not lose the last records before a crash, such as
/// `OSLogDestination`. Don't do file or network I/O here.
public protocol ImmediateLogDestination: LogDestination {
    func writeImmediately(_ record: LogRecord)
}

extension ImmediateLogDestination {
    public func write(_ record: LogRecord) async throws { writeImmediately(record) }
}
