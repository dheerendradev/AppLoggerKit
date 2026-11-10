import AppLoggerCore

/// Captures records in memory, for tests and previews.
///
/// The destination is queued like most real destinations, so call `await logger.flush()`
/// before reading `records`.
///
/// ```swift
/// let (logger, capture) = AppLogger.capturing()
/// await sut.load(logger: logger)
/// await logger.flush()
/// #expect(capture.messages == ["Loading", "Loaded"])
/// ```
public final class InMemoryLogDestination: LogDestination {
    public let id: String
    public let minimumLevel: LogLevel
    private let storage: Locked<[LogRecord]>
    private let capacity: Int?

    /// - Parameter capacity: When set, only the newest `capacity` records are kept.
    public init(id: String = "memory", minimumLevel: LogLevel = .trace, capacity: Int? = nil) {
        self.id = id
        self.minimumLevel = minimumLevel
        self.capacity = capacity
        storage = Locked([])
    }

    public func write(_ record: LogRecord) async throws {
        storage.withLock { records in
            records.append(record)
            if let capacity, records.count > capacity { records.removeFirst(records.count - capacity) }
        }
    }

    public var records: [LogRecord] { storage.value }
    public var messages: [String] { records.map(\.message) }

    public func records(at level: LogLevel) -> [LogRecord] { records.filter { $0.level == level } }
    public func records(matching query: LogQuery) -> [LogRecord] { records.filter(query.matches) }

    public func contains(message: String) -> Bool { records.contains { $0.message == message } }

    public func removeAll() { storage.withLock { $0.removeAll() } }
}

/// A destination that throws on every write, for testing failure isolation.
public struct FailingLogDestination: LogDestination {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    public let id: String
    public let failsOnFlush: Bool

    public init(id: String = "failing", failsOnFlush: Bool = false) {
        self.id = id
        self.failsOnFlush = failsOnFlush
    }

    public func write(_ record: LogRecord) async throws {
        throw Failure(description: "\(id) rejected record \(record.sequence)")
    }

    public func flush() async throws {
        if failsOnFlush { throw Failure(description: "\(id) failed to flush") }
    }
}

extension AppLogger {
    /// A logger that records everything at `minimumLevel` and above in memory.
    public static func capturing(
        subsystem: String = "test",
        minimumLevel: LogLevel = .trace,
        redactor: Redactor = .default,
        additionalDestinations: [any LogDestination] = []
    ) -> (AppLogger, InMemoryLogDestination) {
        let capture = InMemoryLogDestination()
        let logger = AppLogger(configuration: LoggerConfiguration(
            subsystem: subsystem,
            minimumLevel: minimumLevel,
            destinations: [capture] + additionalDestinations,
            redactor: redactor))
        return (logger, capture)
    }
}
