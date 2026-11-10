import AppLoggerCore
import Foundation

/// A log file on disk.
public struct LogFileInfo: Sendable, Hashable, Identifiable {
    public var url: URL
    public var name: String { url.lastPathComponent }
    public var byteCount: Int
    /// When the file was started, from its name.
    public var createdAt: Date
    public var modifiedAt: Date
    /// Whether the store is currently writing to this file.
    public var isActive: Bool

    public var id: URL { url }
}

/// Disk use of the log directory.
public struct LogStorageUsage: Sendable, Hashable {
    public var fileCount: Int
    public var totalBytes: Int
    public var oldestFileDate: Date?
    public var newestModificationDate: Date?
}

/// Lists and names the files of one directory and prefix.
struct LogFileCatalog: Sendable {
    static let fileExtension = "jsonl"

    let directory: URL
    let prefix: String

    func fileName(for date: Date) -> String {
        "\(prefix)-\(Timestamp.compact(date)).\(Self.fileExtension)"
    }

    func creationDate(ofFileNamed name: String) -> Date? {
        guard name.hasPrefix(prefix + "-"), name.hasSuffix("." + Self.fileExtension) else { return nil }
        let stamp = name.dropFirst(prefix.count + 1).dropLast(Self.fileExtension.count + 1)
        return Timestamp.parseCompact(stamp)
    }

    /// Log files, oldest first. A missing directory has no files.
    func files(activeFile: URL? = nil) throws -> [LogFileInfo] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        } catch {
            throw FileLogError.directoryUnavailable(path: directory.path, reason: error.localizedDescription)
        }
        let active = activeFile?.standardizedFileURL.lastPathComponent
        return urls.compactMap { url -> LogFileInfo? in
            guard let created = creationDate(ofFileNamed: url.lastPathComponent),
                let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true
            else { return nil }
            return LogFileInfo(
                url: url,
                byteCount: values.fileSize ?? 0,
                createdAt: created,
                modifiedAt: values.contentModificationDate ?? created,
                isActive: url.lastPathComponent == active)
        }
        .sorted { $0.name < $1.name }
    }
}
