import AppLoggerCore
import Foundation

/// A position in the log files, for paging.
public struct LogCursor: Sendable, Hashable, Codable {
    public var fileName: String
    /// Byte offset of the next unread line.
    public var offset: UInt64
}

public struct LogPage: Sendable {
    public var records: [LogRecord]
    /// Pass to the next `page` call. `nil` when the end of the logs was reached.
    public var nextCursor: LogCursor?
    /// Lines in the scanned range that couldn't be decoded.
    public var malformedLineCount: Int
}

public struct LogStatistics: Sendable, Hashable {
    public var recordCount = 0
    public var countsByLevel: [LogLevel: Int] = [:]
    public var countsByCategory: [String: Int] = [:]
    public var firstTimestamp: Date?
    public var lastTimestamp: Date?
    public var malformedLineCount = 0
    public var fileCount = 0
}

/// Reads, searches and pages through stored logs without loading whole files into memory.
///
/// Files are read in 64 KB chunks, one record at a time. Lines that aren't valid records
/// (truncated writes, edits, unknown levels) are skipped and counted. Files whose time span lies
/// outside the query's dates are not opened.
public struct LogReader: Sendable {
    public let directory: URL
    public let fileNamePrefix: String
    private let store: FileLogStore?
    private var catalog: LogFileCatalog { LogFileCatalog(directory: directory, prefix: fileNamePrefix) }

    /// Reads the store's files, flushing its buffer before each read.
    public init(store: FileLogStore) {
        directory = store.configuration.directory
        fileNamePrefix = store.configuration.fileNamePrefix
        self.store = store
    }

    /// Reads files in `directory`, for example a copy received from a user.
    public init(directory: URL, fileNamePrefix: String = "log") {
        self.directory = directory
        self.fileNamePrefix = fileNamePrefix
        store = nil
    }

    /// Matching records, oldest first.
    public func records(matching query: LogQuery = .all) -> AsyncThrowingStream<LogRecord, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let files = try await prepareFiles()
                    _ = try scan(files, query: query, from: nil) { record, _ in
                        if case .terminated = continuation.yield(record) { return false }
                        return !Task.isCancelled
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Up to `limit` matching records after `cursor`, oldest first.
    public func page(matching query: LogQuery = .all, after cursor: LogCursor? = nil, limit: Int = 200) async throws
        -> LogPage
    {
        let files = try await prepareFiles()
        var records: [LogRecord] = []
        var next: LogCursor?
        let limit = max(1, limit)
        let result = try scan(files, query: query, from: cursor) { record, position in
            records.append(record)
            next = position
            return records.count < limit
        }
        return LogPage(
            records: records, nextCursor: result.reachedEnd ? nil : next, malformedLineCount: result.malformed)
    }

    /// The newest `limit` matching records, oldest first.
    public func tail(matching query: LogQuery = .all, limit: Int = 500) async throws -> [LogRecord] {
        let files = try await prepareFiles()
        let limit = max(1, limit)
        var ring: [LogRecord] = []
        ring.reserveCapacity(limit)
        var start = 0
        _ = try scan(files, query: query, from: nil) { record, _ in
            if ring.count < limit {
                ring.append(record)
            } else {
                ring[start] = record
                start = (start + 1) % limit
            }
            return true
        }
        return Array(ring[start...] + ring[..<start])
    }

    /// Counts of matching records by level and category.
    public func statistics(matching query: LogQuery = .all) async throws -> LogStatistics {
        let files = try await prepareFiles()
        var stats = LogStatistics()
        stats.fileCount = files.count
        let result = try scan(files, query: query, from: nil) { record, _ in
            stats.recordCount += 1
            stats.countsByLevel[record.level, default: 0] += 1
            stats.countsByCategory[record.category, default: 0] += 1
            stats.firstTimestamp = min(stats.firstTimestamp ?? record.timestamp, record.timestamp)
            stats.lastTimestamp = max(stats.lastTimestamp ?? record.timestamp, record.timestamp)
            return true
        }
        stats.malformedLineCount = result.malformed
        return stats
    }

    /// The files this reader would scan, oldest first.
    public func files() async throws -> [LogFileInfo] {
        try await prepareFiles()
    }

    // MARK: Internals

    private func prepareFiles() async throws -> [LogFileInfo] {
        if let store {
            try await store.flush()
            return try await store.files()
        }
        return try catalog.files()
    }

    /// Calls `body` for each matching record with the cursor after it, until `body` returns `false`.
    func scan(
        _ files: [LogFileInfo],
        query: LogQuery,
        from cursor: LogCursor?,
        body: (LogRecord, LogCursor) throws -> Bool
    ) throws -> (reachedEnd: Bool, malformed: Int) {
        let decoder = JSONDecoder()
        var malformed = 0
        for file in files {
            if let cursor, file.name < cursor.fileName { continue }
            // Only the end is reliable: a file can hold records logged before it was opened (queued
            // across a rotation), but none logged after its last write. A minute of slack covers clock skew.
            guard query.overlaps(start: .distantPast, end: file.modifiedAt + 60) else { continue }
            let offset = cursor.flatMap { $0.fileName == file.name ? $0.offset : nil } ?? 0
            var reader: LineReader
            do {
                reader = try LineReader(url: file.url, offset: offset)
            } catch {
                continue  // Deleted by retention since it was listed.
            }
            defer { reader.close() }
            while let line = try reader.next() {
                guard !line.data.isEmpty else { continue }
                guard let record = try? decoder.decode(LogRecord.self, from: line.data) else {
                    malformed += 1
                    continue
                }
                guard query.matches(record) else { continue }
                if try !body(record, LogCursor(fileName: file.name, offset: line.nextOffset)) {
                    return (false, malformed)
                }
            }
        }
        return (true, malformed)
    }
}
