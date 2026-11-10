import AppLoggerCore
import Foundation

/// Describes the app in an export manifest. Contains no device or user identifiers.
public struct ExportAppInfo: Sendable, Hashable, Codable {
    public var name: String
    public var version: String
    public var build: String
    public var bundleIdentifier: String

    public init(name: String, version: String, build: String, bundleIdentifier: String) {
        self.name = name
        self.version = version
        self.build = build
        self.bundleIdentifier = bundleIdentifier
    }

    /// Read from the main bundle.
    public static var current: ExportAppInfo {
        let info = Bundle.main.infoDictionary ?? [:]
        return ExportAppInfo(
            name: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String
                ?? ProcessInfo.processInfo.processName,
            version: info["CFBundleShortVersionString"] as? String ?? "",
            build: info["CFBundleVersion"] as? String ?? "",
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "")
    }
}

/// What to export and how.
public struct LogExportRequest: Sendable {
    public enum Format: String, Sendable, Hashable, Codable, CaseIterable {
        /// One JSON record per line (`.jsonl`).
        case jsonLines
        /// One formatted line per record (`.txt`).
        case plainText
        /// A `.zip` with `logs.jsonl`, `logs.txt` and `manifest.json`.
        case zip
    }

    public var format: Format
    public var query: LogQuery
    /// Upper bound for the log payload (the JSON Lines size, or the text size for `.plainText`).
    /// When the matching records exceed it, the oldest are left out and `truncated` is set.
    public var maxBytes: Int?
    /// Applied to every exported record. The default redacts private values, sensitive keys
    /// and credential patterns, whatever the file destination stored.
    public var redactor: Redactor
    public var textFormatter: TextLogFormatter
    /// A support reference or short note for the recipient, such as a ticket number. It is
    /// passed through `redactor`'s patterns, but don't put personal data in it.
    public var note: String?
    /// Adds `manifest.json` to ZIP exports. Other formats return the manifest in `LogExport` only.
    public var includeManifest: Bool
    public var appInfo: ExportAppInfo
    /// Defaults to `LogExporter.defaultExportDirectory`.
    public var destinationDirectory: URL?
    /// File name without extension. Defaults to `logs-<UTC timestamp>`.
    public var fileName: String?

    public init(
        format: Format = .zip,
        query: LogQuery = .all,
        maxBytes: Int? = 10 * 1024 * 1024,
        redactor: Redactor = .strict,
        textFormatter: TextLogFormatter = TextLogFormatter(
            options: .all, timestampStyle: .iso8601, timeZone: TimeZone(identifier: "UTC")!),
        note: String? = nil,
        includeManifest: Bool = true,
        appInfo: ExportAppInfo = .current,
        destinationDirectory: URL? = nil,
        fileName: String? = nil
    ) {
        self.format = format
        self.query = query
        self.maxBytes = maxBytes
        self.redactor = redactor
        self.textFormatter = textFormatter
        self.note = note
        self.includeManifest = includeManifest
        self.appInfo = appInfo
        self.destinationDirectory = destinationDirectory
        self.fileName = fileName
    }
}

/// Describes an export. Written as `manifest.json` in ZIP exports.
public struct LogExportManifest: Sendable, Hashable, Codable {
    public struct File: Sendable, Hashable, Codable {
        public var name: String
        public var byteCount: Int
    }

    public static let currentFormatVersion = 1

    public var formatVersion: Int
    public var recordSchemaVersion: Int
    public var exportedAt: String
    public var app: ExportAppInfo
    public var operatingSystem: String
    public var operatingSystemVersion: String
    public var note: String?
    public var recordCount: Int
    public var truncated: Bool
    public var malformedLinesSkipped: Int
    public var firstRecordAt: String?
    public var lastRecordAt: String?
    /// Log files the records were read from.
    public var sourceFiles: [String]
    /// Log payload files in the export (the manifest doesn't list itself).
    public var files: [File]
}

/// The result of an export.
public struct LogExport: Sendable, Hashable {
    /// The exported file. Present it with `ShareLink` or `UIActivityViewController`.
    public var url: URL
    public var format: LogExportRequest.Format
    public var recordCount: Int
    public var byteCount: Int
    public var truncated: Bool
    public var manifest: LogExportManifest
}

/// Writes filtered, redacted, size-limited copies of the logs for sharing.
///
/// Exports run off the main actor. The exporter only produces a file URL; presenting a share
/// sheet is up to the host app (see `AppLoggerUI` for helpers).
public struct LogExporter: Sendable {
    public let reader: LogReader

    public init(store: FileLogStore) {
        reader = LogReader(store: store)
    }

    public init(reader: LogReader) {
        self.reader = reader
    }

    /// `tmp/AppLoggerKitExports`. The system may purge it; call `removeExports()` after sharing.
    public static var defaultExportDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("AppLoggerKitExports", isDirectory: true)
    }

    public func export(_ request: LogExportRequest = LogExportRequest()) async throws -> LogExport {
        let directory = request.destinationDirectory ?? Self.defaultExportDirectory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw FileLogError.directoryUnavailable(path: directory.path, reason: error.localizedDescription)
        }

        let files = try await reader.files()
        let collected = try collect(from: files, request: request)
        let jsonLines = collected.lines.reduce(into: Data()) { $0.append($1.json) }
        let text = collected.lines.reduce(into: Data()) { $0.append($1.text) }

        let exportedAt = Date()
        let baseName = request.fileName ?? "logs-\(Timestamp.compact(exportedAt))"
        var manifest = LogExportManifest(
            formatVersion: LogExportManifest.currentFormatVersion,
            recordSchemaVersion: LogRecord.schemaVersion,
            exportedAt: Timestamp.iso8601(exportedAt),
            app: request.appInfo,
            operatingSystem: Self.operatingSystemName,
            operatingSystemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            note: request.note.map { request.redactor.redact(text: $0) },
            recordCount: collected.lines.count,
            truncated: collected.truncated,
            malformedLinesSkipped: collected.malformed,
            firstRecordAt: collected.first.map(Timestamp.iso8601),
            lastRecordAt: collected.last.map(Timestamp.iso8601),
            sourceFiles: files.map(\.name),
            files: [])

        let output: Data
        let url: URL
        switch request.format {
        case .jsonLines:
            output = jsonLines
            url = directory.appendingPathComponent(baseName + ".jsonl")
            manifest.files = [.init(name: url.lastPathComponent, byteCount: output.count)]
        case .plainText:
            output = text
            url = directory.appendingPathComponent(baseName + ".txt")
            manifest.files = [.init(name: url.lastPathComponent, byteCount: output.count)]
        case .zip:
            url = directory.appendingPathComponent(baseName + ".zip")
            manifest.files = [
                .init(name: "logs.jsonl", byteCount: jsonLines.count),
                .init(name: "logs.txt", byteCount: text.count),
            ]
            var archive = ZipArchiveWriter(date: exportedAt)
            try archive.add(name: "logs.jsonl", contents: jsonLines)
            try archive.add(name: "logs.txt", contents: text)
            if request.includeManifest {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                try archive.add(name: "manifest.json", contents: try encoder.encode(manifest))
            }
            output = archive.finish()
        }

        do {
            try output.write(to: url, options: .atomic)
        } catch {
            throw FileLogError.exportFailed(reason: error.localizedDescription)
        }
        return LogExport(
            url: url, format: request.format, recordCount: collected.lines.count, byteCount: output.count,
            truncated: collected.truncated, manifest: manifest)
    }

    /// Deletes previous exports in `directory`.
    public static func removeExports(in directory: URL = defaultExportDirectory) throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    // MARK: Internals

    private struct Line {
        var json: Data
        var text: Data
        var timestamp: Date
    }

    private struct Collected {
        var lines: [Line] = []
        var truncated = false
        var malformed = 0
        var first: Date? { lines.first?.timestamp }
        var last: Date? { lines.last?.timestamp }
    }

    /// Matching, redacted lines. With a byte limit, keeps the newest lines that fit.
    private func collect(from files: [LogFileInfo], request: LogExportRequest) throws -> Collected {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var collected = Collected()
        var head = 0  // Index of the oldest kept line; lines before it are dropped lazily.
        var payloadBytes = 0

        func size(_ line: Line) -> Int { request.format == .plainText ? line.text.count : line.json.count }

        let result = try reader.scan(files, query: request.query, from: nil) { record, _ in
            let redacted = request.redactor.redact(record)
            var json = try encoder.encode(redacted)
            json.append(0x0A)
            let text = Data((request.textFormatter.format(redacted) + "\n").utf8)
            let line = Line(json: json, text: text, timestamp: redacted.timestamp)
            collected.lines.append(line)
            payloadBytes += size(line)
            if let maxBytes = request.maxBytes {
                while payloadBytes > maxBytes, head < collected.lines.count {
                    payloadBytes -= size(collected.lines[head])
                    head += 1
                    collected.truncated = true
                }
                if head > 1024, head * 2 > collected.lines.count {
                    collected.lines.removeFirst(head)
                    head = 0
                }
            }
            return true
        }
        collected.lines.removeFirst(head)
        collected.malformed = result.malformed
        return collected
    }

    private static var operatingSystemName: String {
        #if targetEnvironment(macCatalyst)
            "macCatalyst"
        #elseif os(iOS)
            "iOS"
        #elseif os(macOS)
            "macOS"
        #elseif os(tvOS)
            "tvOS"
        #elseif os(watchOS)
            "watchOS"
        #elseif os(visionOS)
            "visionOS"
        #else
            "unknown"
        #endif
    }
}
