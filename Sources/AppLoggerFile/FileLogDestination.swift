import AppLoggerCore
import Foundation

/// Writes records to JSON Lines files through a `FileLogStore`.
///
/// ```swift
/// let file = FileLogDestination(configuration: .default)
/// let logger = AppLogger(configuration: .init(subsystem: "com.example.myapp", destinations: [file]))
/// let reader = LogReader(store: file.store)
/// ```
///
/// Encoding and file I/O run on the store's actor, off the main thread. Records are written in
/// the order the logger dispatched them.
public struct FileLogDestination: LogDestination {
    public let id: String
    public let minimumLevel: LogLevel
    public let store: FileLogStore

    public init(configuration: FileLogConfiguration = .default, id: String = "file") {
        self.init(store: FileLogStore(configuration: configuration), id: id)
    }

    public init(store: FileLogStore, id: String = "file") {
        self.id = id
        self.store = store
        minimumLevel = store.configuration.minimumLevel
    }

    public func write(_ record: LogRecord) async throws {
        try await store.append(record)
    }

    public func flush() async throws {
        try await store.flush()
    }
}
