import AppLoggerCore
import Foundation

/// Settings for `FileLogDestination` and `FileLogStore`.
///
/// File logging is opt-in: nothing is written to disk unless the host app adds a file destination.
public struct FileLogConfiguration: Sendable {
    /// When to start a new file.
    public struct Rotation: Sendable, Hashable {
        /// Start a new file before one would grow beyond this many bytes.
        public var maxFileSize: Int?
        /// Start a new file when the current one is this old.
        public var interval: TimeInterval?

        public init(maxFileSize: Int? = 5 * 1024 * 1024, interval: TimeInterval? = 24 * 60 * 60) {
            self.maxFileSize = maxFileSize
            self.interval = interval
        }

        /// 5 MB or 24 hours, whichever comes first.
        public static let `default` = Rotation()
        public static let never = Rotation(maxFileSize: nil, interval: nil)
    }

    /// Which closed files to delete. The file being written is never deleted.
    public struct Retention: Sendable, Hashable {
        /// Maximum number of files, including the active one.
        public var maxFileCount: Int?
        /// Maximum bytes across all files, including the active one.
        public var maxTotalBytes: Int?
        /// Files not modified for this long are deleted.
        public var maxAge: TimeInterval?

        public init(
            maxFileCount: Int? = 10, maxTotalBytes: Int? = 50 * 1024 * 1024, maxAge: TimeInterval? = 7 * 24 * 60 * 60
        ) {
            self.maxFileCount = maxFileCount
            self.maxTotalBytes = maxTotalBytes
            self.maxAge = maxAge
        }

        /// 10 files, 50 MB, 7 days.
        public static let `default` = Retention()
        public static let unlimited = Retention(maxFileCount: nil, maxTotalBytes: nil, maxAge: nil)
    }

    public enum OpeningBehavior: Sendable, Hashable {
        /// Continue the newest file if it hasn't reached a rotation limit.
        case appendToLatest
        /// Start a new file the first time a store writes.
        case startNewFile
    }

    /// Data protection for new log files on iOS, iPadOS and Mac Catalyst. Ignored on macOS.
    ///
    /// This is the operating system's file protection, not encryption managed by AppLoggerKit.
    /// With `.complete`, writes fail while the device is locked; those records are reported as
    /// destination failures.
    public enum Protection: Sendable, Hashable {
        case none
        case complete
        case completeUnlessOpen
        case completeUntilFirstUserAuthentication
    }

    public var directory: URL
    /// Files are named `<prefix>-<UTC timestamp>.jsonl`.
    public var fileNamePrefix: String
    public var minimumLevel: LogLevel
    public var rotation: Rotation
    public var retention: Retention
    public var openingBehavior: OpeningBehavior
    public var protection: Protection
    /// Bytes collected before writing to disk. `0` writes every record as it arrives.
    /// Buffered records are written by `flush()`, on rotation and when the buffer fills.
    public var bufferSize: Int
    /// Runs on every record before it is written. The default also redacts private values.
    public var redactor: Redactor
    /// Writing stops, and records are reported as failures, while the volume has less free space than this.
    public var minimumFreeSpace: Int64
    /// Marks the log directory as excluded from iCloud and device backups.
    public var excludeFromBackup: Bool

    public init(
        directory: URL = FileLogConfiguration.defaultDirectory(),
        fileNamePrefix: String = "log",
        minimumLevel: LogLevel = .trace,
        rotation: Rotation = .default,
        retention: Retention = .default,
        openingBehavior: OpeningBehavior = .appendToLatest,
        protection: Protection = .completeUntilFirstUserAuthentication,
        bufferSize: Int = 0,
        redactor: Redactor = .strict,
        minimumFreeSpace: Int64 = 20 * 1024 * 1024,
        excludeFromBackup: Bool = true
    ) {
        self.directory = directory
        self.fileNamePrefix = fileNamePrefix
        self.minimumLevel = minimumLevel
        self.rotation = rotation
        self.retention = retention
        self.openingBehavior = openingBehavior
        self.protection = protection
        self.bufferSize = max(0, bufferSize)
        self.redactor = redactor
        self.minimumFreeSpace = max(0, minimumFreeSpace)
        self.excludeFromBackup = excludeFromBackup
    }

    public static var `default`: FileLogConfiguration { FileLogConfiguration() }

    /// `Application Support/AppLoggerKit/Logs`. On macOS the app's bundle identifier is inserted
    /// after `Application Support`, because that folder is shared between apps there.
    public static func defaultDirectory() -> URL {
        let fileManager = FileManager.default
        var base =
            fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        #if os(macOS)
            base.appendPathComponent(Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName)
        #endif
        base.appendPathComponent("AppLoggerKit", isDirectory: true)
        base.appendPathComponent("Logs", isDirectory: true)
        return base
    }
}

/// Errors thrown by the file store, reader and exporter.
public enum FileLogError: Error, Sendable, Hashable, LocalizedError {
    case directoryUnavailable(path: String, reason: String)
    case insufficientStorage(availableBytes: Int64, requiredBytes: Int64)
    case writeFailed(reason: String)
    case encodingFailed(reason: String)
    case exportFailed(reason: String)

    public var errorDescription: String? {
        switch self {
        case .directoryUnavailable(let path, let reason): "Log directory \(path) is unavailable: \(reason)"
        case .insufficientStorage(let available, let required):
            "Not enough free space for logs: \(available) bytes available, \(required) required"
        case .writeFailed(let reason): "Writing the log file failed: \(reason)"
        case .encodingFailed(let reason): "Encoding a log record failed: \(reason)"
        case .exportFailed(let reason): "Exporting logs failed: \(reason)"
        }
    }
}
