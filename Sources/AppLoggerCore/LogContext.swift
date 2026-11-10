/// Operation context attached to every record logged inside a scope.
///
/// Context is stored in a task-local value:
/// - it applies to all loggers called within the scope, synchronously or with `await`;
/// - child tasks (`async let`, task groups) and unstructured `Task { }` inherit it;
/// - `Task.detached`, GCD queues, `Thread`s and completion handlers called from other queues
///   don't. Capture the identifier and open a new scope there.
///
/// Nested scopes merge, and inner values win.
///
/// ```swift
/// try await LogContext.withCorrelationID(UUID().uuidString) {
///     logger.info("Fetching profile")   // context: correlationID=…
///     try await api.loadProfile()
/// }
/// ```
///
/// Identifiers are supplied by the host app. AppLoggerKit never generates device or user identifiers.
public enum LogContext {
    public static let correlationIDKey = "correlationID"
    public static let requestIDKey = "requestID"
    public static let sessionIDKey = "sessionID"

    /// The context for the current task.
    @TaskLocal public static var current: [String: String] = [:]

    /// Runs `operation` with `values` merged into the current context.
    public static func with<R>(_ values: [String: String], operation: () throws -> R) rethrows -> R {
        try $current.withValue(merged(values), operation: operation)
    }

    /// Runs `operation` with `values` merged into the current context.
    public static func with<R>(
        _ values: [String: String],
        isolation: isolated (any Actor)? = #isolation,
        operation: () async throws -> R
    ) async rethrows -> R {
        try await $current.withValue(merged(values), operation: operation)
    }

    public static func withCorrelationID<R>(_ id: String, operation: () throws -> R) rethrows -> R {
        try with([correlationIDKey: id], operation: operation)
    }

    public static func withCorrelationID<R>(
        _ id: String,
        isolation: isolated (any Actor)? = #isolation,
        operation: () async throws -> R
    ) async rethrows -> R {
        try await with([correlationIDKey: id], operation: operation)
    }

    private static func merged(_ values: [String: String]) -> [String: String] {
        current.merging(values) { _, new in new }
    }
}
