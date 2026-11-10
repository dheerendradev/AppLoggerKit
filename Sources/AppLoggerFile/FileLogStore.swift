import AppLoggerCore
import Foundation

/// Owns a log directory: appends records as JSON Lines, rotates files and applies retention.
///
/// The store is an actor, so writes, rotation and cleanup are serialized and never run on the
/// main actor. Use one store per directory and prefix; two stores writing the same files would
/// interleave. Share the store with `LogReader` and `LogExporter` so they can flush it first.
///
/// **Robustness.**
/// - Each record is one line ending in `\n`. If the app stopped in the middle of a line, the
///   store ends that line before appending, and readers skip it as malformed.
/// - When the volume has less than `minimumFreeSpace` free, records are rejected with
///   `FileLogError.insufficientStorage` instead of filling the disk. Space is rechecked every
///   256 writes and on every rotation.
/// - If the active file or directory disappears, or a write fails, the file is closed and a
///   new one is opened on the next record.
public actor FileLogStore {
    public nonisolated let configuration: FileLogConfiguration
    nonisolated let catalog: LogFileCatalog
    private let now: @Sendable () -> Date
    private let availableSpace: @Sendable (URL) -> Int64?
    private let encoder: JSONEncoder

    private var handle: FileHandle?
    private var activeFile: URL?
    private var activeSize = 0
    private var activeCreatedAt = Date.distantPast
    private var buffer = Data()
    private var hasOpenedOnce = false
    private var writesSinceCheck = FileLogStore.checkInterval  // Check on the first write.
    private var hasLowSpace = false
    private var lastAvailableSpace: Int64 = 0

    static let checkInterval = 256

    public init(configuration: FileLogConfiguration = .default) {
        self.init(configuration: configuration, now: { Date() }, availableSpace: Self.volumeAvailableSpace)
    }

    /// For tests: a controllable clock and free-space probe.
    init(
        configuration: FileLogConfiguration,
        now: @escaping @Sendable () -> Date,
        availableSpace: @escaping @Sendable (URL) -> Int64?
    ) {
        self.configuration = configuration
        catalog = LogFileCatalog(directory: configuration.directory, prefix: configuration.fileNamePrefix)
        self.now = now
        self.availableSpace = availableSpace
        encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    }

    // MARK: Writing

    /// Redacts, encodes and appends `record`.
    public func append(_ record: LogRecord) throws {
        var line: Data
        do {
            line = try encoder.encode(configuration.redactor.redact(record))
        } catch {
            throw FileLogError.encodingFailed(reason: error.localizedDescription)
        }
        line.append(0x0A)

        try prepareActiveFile(adding: line.count)
        buffer.append(line)
        activeSize += line.count
        if buffer.count >= configuration.bufferSize { try writeBuffer() }
    }

    /// Writes buffered records and asks the system to persist the active file.
    public func flush() throws {
        try writeBuffer()
        try handle?.synchronize()
    }

    /// Flushes and closes the active file. The next record opens a file again.
    public func close() throws {
        defer { closeHandle() }
        try flush()
    }

    /// Closes the active file and starts a new one with the next record, then applies retention.
    public func rotate() throws {
        try writeBuffer()
        closeHandle()
        hasOpenedOnce = true  // The next file is new even with `.appendToLatest`.
        try enforceRetention()
    }

    // MARK: Files and cleanup

    /// The file being written, if one is open.
    public var activeFileURL: URL? { activeFile }

    /// Log files, oldest first.
    public func files() throws -> [LogFileInfo] {
        try writeBuffer()
        return try catalog.files(activeFile: activeFile)
    }

    public func storageUsage() throws -> LogStorageUsage {
        let files = try files()
        return LogStorageUsage(
            fileCount: files.count,
            totalBytes: files.reduce(0) { $0 + $1.byteCount },
            oldestFileDate: files.first?.createdAt,
            newestModificationDate: files.map(\.modifiedAt).max())
    }

    /// Deletes closed files that exceed the retention limits. Returns the deleted files.
    @discardableResult
    public func enforceRetention() throws -> [URL] {
        let retention = configuration.retention
        var files = try catalog.files(activeFile: activeFile)
        var deleted: [URL] = []

        func delete(_ file: LogFileInfo) {
            guard !file.isActive else { return }
            // Drop it from the list even if removal fails, so the limits below always terminate.
            files.removeAll { $0.url == file.url }
            if (try? FileManager.default.removeItem(at: file.url)) != nil { deleted.append(file.url) }
        }

        if let maxAge = retention.maxAge {
            let cutoff = now().addingTimeInterval(-maxAge)
            for file in files where file.modifiedAt < cutoff { delete(file) }
        }
        if let maxCount = retention.maxFileCount {
            while files.count > max(1, maxCount), let oldest = files.first(where: { !$0.isActive }) { delete(oldest) }
        }
        if let maxBytes = retention.maxTotalBytes {
            // Reserve room for the active file to grow to its rotation size, so the total stays under the limit.
            let reserved = max(activeSize, configuration.rotation.maxFileSize ?? 0)
            func closedBytes() -> Int { files.filter { !$0.isActive }.reduce(0) { $0 + $1.byteCount } }
            while closedBytes() + reserved > maxBytes, let oldest = files.first(where: { !$0.isActive }) {
                delete(oldest)
            }
        }
        return deleted
    }

    /// Deletes closed files last modified before `date`.
    @discardableResult
    public func deleteFiles(olderThan date: Date) throws -> [URL] {
        let stale = try catalog.files(activeFile: activeFile).filter { !$0.isActive && $0.modifiedAt < date }
        for file in stale { try? FileManager.default.removeItem(at: file.url) }
        return stale.map(\.url)
    }

    /// Closes the active file and deletes every log file, including buffered records.
    public func deleteAll() throws {
        buffer.removeAll()
        closeHandle()
        hasOpenedOnce = true
        for file in try catalog.files() {
            do {
                try FileManager.default.removeItem(at: file.url)
            } catch {
                throw FileLogError.writeFailed(reason: error.localizedDescription)
            }
        }
    }

    // MARK: Internals

    private func prepareActiveFile(adding byteCount: Int) throws {
        writesSinceCheck += 1
        if writesSinceCheck >= Self.checkInterval {
            writesSinceCheck = 0
            refreshSpace()
            if let activeFile, !exists(activeFile) { closeHandle() }  // Deleted from outside.
        }
        if hasLowSpace {
            throw FileLogError.insufficientStorage(
                availableBytes: lastAvailableSpace, requiredBytes: configuration.minimumFreeSpace)
        }
        if handle == nil {
            try openFile()
        } else if shouldRotate(adding: byteCount) {
            try writeBuffer()
            closeHandle()
            try openFile(forceNew: true)
            try enforceRetention()
        }
    }

    private func shouldRotate(adding byteCount: Int) -> Bool {
        if let maxSize = configuration.rotation.maxFileSize, activeSize > 0, activeSize + byteCount > maxSize {
            return true
        }
        if let interval = configuration.rotation.interval, now().timeIntervalSince(activeCreatedAt) >= interval {
            return true
        }
        return false
    }

    private func openFile(forceNew: Bool = false) throws {
        let fileManager = FileManager.default
        let directory = configuration.directory
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            if configuration.excludeFromBackup {
                var url = directory
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? url.setResourceValues(values)
            }
        } catch {
            throw FileLogError.directoryUnavailable(path: directory.path, reason: error.localizedDescription)
        }
        refreshSpace()
        writesSinceCheck = 0
        if hasLowSpace {
            throw FileLogError.insufficientStorage(
                availableBytes: lastAvailableSpace, requiredBytes: configuration.minimumFreeSpace)
        }

        let isFirstOpen = !hasOpenedOnce
        hasOpenedOnce = true
        if !forceNew, isFirstOpen, configuration.openingBehavior == .appendToLatest,
            let latest = try catalog.files().last, canContinue(latest)
        {
            try openExisting(latest)
        } else {
            try createFile()
        }
        if isFirstOpen { try enforceRetention() }
    }

    private func canContinue(_ file: LogFileInfo) -> Bool {
        if let maxSize = configuration.rotation.maxFileSize, file.byteCount >= maxSize { return false }
        if let interval = configuration.rotation.interval, now().timeIntervalSince(file.createdAt) >= interval {
            return false
        }
        return true
    }

    private func openExisting(_ file: LogFileInfo) throws {
        do {
            let handle = try FileHandle(forUpdating: file.url)
            var size = try handle.seekToEnd()
            // A previous run may have stopped mid-line. End that line so the next record starts cleanly.
            if size > 0 {
                try handle.seek(toOffset: size - 1)
                if try handle.read(upToCount: 1) != Data([0x0A]) {
                    try handle.write(contentsOf: Data([0x0A]))
                    size += 1
                }
            }
            self.handle = handle
            activeFile = file.url
            activeSize = Int(size)
            activeCreatedAt = file.createdAt
        } catch {
            throw FileLogError.writeFailed(reason: error.localizedDescription)
        }
    }

    private func createFile() throws {
        var created = now()
        var url = configuration.directory.appendingPathComponent(catalog.fileName(for: created))
        // Two rotations within one millisecond: move the name forward so names stay unique and sorted.
        while exists(url) {
            created = created.addingTimeInterval(0.001)
            url = configuration.directory.appendingPathComponent(catalog.fileName(for: created))
        }
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: protectionAttributes) else {
            throw FileLogError.directoryUnavailable(
                path: configuration.directory.path, reason: "Could not create \(url.lastPathComponent)")
        }
        do {
            handle = try FileHandle(forWritingTo: url)
        } catch {
            throw FileLogError.writeFailed(reason: error.localizedDescription)
        }
        activeFile = url
        activeSize = 0
        activeCreatedAt = Timestamp.truncated(created)
    }

    private func writeBuffer() throws {
        guard !buffer.isEmpty else { return }
        guard let handle else {
            buffer.removeAll()
            return
        }
        do {
            try handle.write(contentsOf: buffer)
            buffer.removeAll(keepingCapacity: true)
        } catch {
            buffer.removeAll()
            closeHandle()
            throw FileLogError.writeFailed(reason: error.localizedDescription)
        }
    }

    private func closeHandle() {
        try? handle?.close()
        handle = nil
        activeFile = nil
        activeSize = 0
    }

    private func refreshSpace() {
        guard configuration.minimumFreeSpace > 0,
            let available = availableSpace(configuration.directory)
        else {
            hasLowSpace = false
            return
        }
        lastAvailableSpace = available
        hasLowSpace = available < configuration.minimumFreeSpace
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private var protectionAttributes: [FileAttributeKey: Any]? {
        #if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
            let type: FileProtectionType
            switch configuration.protection {
            case .none: type = .none
            case .complete: type = .complete
            case .completeUnlessOpen: type = .completeUnlessOpen
            case .completeUntilFirstUserAuthentication: type = .completeUntilFirstUserAuthentication
            }
            return [.protectionKey: type]
        #else
            return nil
        #endif
    }

    /// Free space on the volume holding `url`, or its nearest existing parent.
    static func volumeAvailableSpace(_ url: URL) -> Int64? {
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 {
            probe.deleteLastPathComponent()
        }
        #if os(macOS)
            let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityKey])
            return values?.volumeAvailableCapacity.map(Int64.init)
        #else
            let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            return values?.volumeAvailableCapacityForImportantUsage
        #endif
    }
}
