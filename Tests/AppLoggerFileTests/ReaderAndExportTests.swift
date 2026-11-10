import AppLoggerCore
import Foundation
import Testing
@testable import AppLoggerFile

@Suite("Reader and export")
struct ReaderAndExportTests {
    private func filledStore(count: Int = 20) async throws -> FileLogStore {
        let store = makeStore { $0.rotation = .init(maxFileSize: 1_200, interval: nil); $0.retention = .unlimited }
        let levels: [LogLevel] = [.debug, .info, .warning, .error]
        for index in 0..<count {
            try await store.append(record(
                "event \(index)", levels[index % 4], category: index.isMultiple(of: 2) ? "even" : "odd",
                metadata: ["index": .public(index)], sequence: UInt64(index + 1)))
        }
        return store
    }

    @Test func streamsRecordsAcrossFilesInOrder() async throws {
        let store = try await filledStore()
        #expect(try await store.files().count > 1)
        var messages: [String] = []
        for try await record in LogReader(store: store).records(matching: LogQuery(includeCategories: ["even"])) {
            messages.append(record.message)
        }
        #expect(messages == stride(from: 0, to: 20, by: 2).map { "event \($0)" })
    }

    @Test func pagesWithCursors() async throws {
        let reader = LogReader(store: try await filledStore())
        var cursor: LogCursor?
        var pages: [[String]] = []
        repeat {
            let page = try await reader.page(after: cursor, limit: 6)
            pages.append(page.records.map(\.message))
            cursor = page.nextCursor
        } while cursor != nil
        #expect(pages.flatMap { $0 } == (0..<20).map { "event \($0)" })
        #expect(pages.first?.count == 6)
    }

    @Test func tailFiltersAndStatistics() async throws {
        let reader = LogReader(store: try await filledStore())
        let errors = try await reader.tail(matching: LogQuery(minimumLevel: .warning), limit: 3)
        #expect(errors.map(\.message) == ["event 15", "event 18", "event 19"])
        #expect(try await reader.tail(matching: LogQuery(text: "EVENT 1"), limit: 100).count == 11)
        #expect(try await reader.tail(matching: LogQuery(metadata: ["index": "7"])).map(\.message) == ["event 7"])

        let stats = try await reader.statistics()
        #expect(stats.recordCount == 20)
        #expect(stats.countsByLevel == [.debug: 5, .info: 5, .warning: 5, .error: 5])
        #expect(stats.countsByCategory == ["even": 10, "odd": 10])
        #expect(stats.malformedLineCount == 0)
        #expect(stats.fileCount > 1)
    }

    @Test func dateRangeFiltering() async throws {
        let store = makeStore()
        let now = Date()
        try await store.append(record("hour ago", at: now.addingTimeInterval(-3_600)))
        try await store.append(record("minute ago", at: now.addingTimeInterval(-60)))
        try await store.append(record("now", at: now))
        let reader = LogReader(store: store)
        let recent = try await reader.tail(matching: LogQuery(since: now.addingTimeInterval(-120)))
        #expect(recent.map(\.message) == ["minute ago", "now"])
        let older = try await reader.tail(matching: LogQuery(until: now.addingTimeInterval(-120)))
        #expect(older.map(\.message) == ["hour ago"])
        let future = try await reader.tail(matching: LogQuery(since: now.addingTimeInterval(86_400)))
        #expect(future.isEmpty)
    }

    @Test func malformedLinesAreSkippedAndCounted() async throws {
        let directory = temporaryDirectory()
        let store = makeStore(directory)
        try await store.append(record("good 1"))
        try await store.close()
        let url = try #require(try await store.files().first?.url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("garbage\n{\"schema\":1}\n\n".utf8))
        try handle.close()
        try await store.append(record("good 2"))

        let page = try await LogReader(directory: directory).page()
        #expect(page.records.map(\.message) == ["good 1", "good 2"])
        #expect(page.malformedLineCount == 2)
    }

    @Test func readerOfAMissingDirectoryIsEmpty() async throws {
        let reader = LogReader(directory: temporaryDirectory())
        #expect(try await reader.tail().isEmpty)
        #expect(try await reader.statistics().recordCount == 0)
    }

    @Test func exportsJSONLinesWithRedactionAndQuery() async throws {
        let store = makeStore { $0.redactor = .minimal }  // Stores private values, to prove export redacts them.
        try await store.append(record("Opened", .info, metadata: ["user": .private("Ada Lovelace"), "screen": "home"]))
        try await store.append(record("Fetch failed token=abc", .error))
        let export = try await LogExporter(store: store).export(LogExportRequest(
            format: .jsonLines, query: LogQuery(minimumLevel: .info),
            destinationDirectory: temporaryDirectory(), fileName: "support"))

        #expect(export.url.lastPathComponent == "support.jsonl")
        #expect(export.recordCount == 2)
        #expect(!export.truncated)
        let text = try String(contentsOf: export.url, encoding: .utf8)
        #expect(!text.contains("Lovelace"))
        #expect(!text.contains("abc"))
        #expect(text.contains("token=<redacted>"))
        #expect(text.contains(#""screen":"home""#))
        #expect(export.byteCount == text.utf8.count)
    }

    @Test func exportsPlainText() async throws {
        let store = makeStore()
        try await store.append(record("Hello", .warning, category: "greeting"))
        let export = try await LogExporter(store: store).export(LogExportRequest(
            format: .plainText, destinationDirectory: temporaryDirectory()))
        let text = try String(contentsOf: export.url, encoding: .utf8)
        #expect(export.url.pathExtension == "txt")
        #expect(text.hasSuffix("WARN  [s:greeting] Hello\n"))
        #expect(text.contains("Z WARN"))
    }

    @Test func exportsZipWithManifest() async throws {
        let store = try await filledStore()
        let request = LogExportRequest(
            format: .zip,
            note: "Ticket 4821, password=letmein",
            appInfo: ExportAppInfo(name: "Demo", version: "1.2", build: "34", bundleIdentifier: "com.example.demo"),
            destinationDirectory: temporaryDirectory())
        let export = try await LogExporter(store: store).export(request)
        #expect(export.url.pathExtension == "zip")

        let entries = try ZipArchiveReader.entries(of: Data(contentsOf: export.url))
        #expect(Set(entries.keys) == ["logs.jsonl", "logs.txt", "manifest.json"])
        let jsonLines = String(decoding: try #require(entries["logs.jsonl"]), as: UTF8.self)
        #expect(jsonLines.split(separator: "\n").count == 20)
        #expect(String(decoding: try #require(entries["logs.txt"]), as: UTF8.self).split(separator: "\n").count == 20)

        let manifest = try JSONDecoder().decode(LogExportManifest.self, from: try #require(entries["manifest.json"]))
        #expect(manifest == export.manifest)
        #expect(manifest.recordCount == 20)
        #expect(manifest.app.version == "1.2")
        #expect(manifest.note == "Ticket 4821, password=<redacted>")
        #expect(manifest.recordSchemaVersion == LogRecord.schemaVersion)
        #expect(manifest.sourceFiles.count == (try await store.files().count))
        #expect(manifest.files.map(\.name) == ["logs.jsonl", "logs.txt"])
        #expect(manifest.files[0].byteCount == entries["logs.jsonl"]?.count)
        #expect(manifest.firstRecordAt != nil && manifest.lastRecordAt != nil)
        #expect(!manifest.operatingSystemVersion.isEmpty)
    }

    @Test func sizeLimitKeepsTheNewestRecords() async throws {
        let store = try await filledStore(count: 200)
        let export = try await LogExporter(store: store).export(LogExportRequest(
            format: .jsonLines, maxBytes: 4_000, destinationDirectory: temporaryDirectory()))
        #expect(export.truncated)
        #expect(export.byteCount <= 4_000)
        #expect(export.recordCount > 5)
        let messages = try lines(of: export.url).map {
            try JSONDecoder().decode(LogRecord.self, from: Data($0.utf8)).message
        }
        #expect(messages.last == "event 199")
        #expect(messages == (200 - messages.count..<200).map { "event \($0)" })
    }

    @Test func removeExportsDeletesTheDirectory() async throws {
        let directory = temporaryDirectory()
        let store = makeStore()
        try await store.append(record("x"))
        _ = try await LogExporter(store: store).export(LogExportRequest(destinationDirectory: directory))
        try LogExporter.removeExports(in: directory)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test func zipWriterProducesValidArchives() throws {
        #expect(CRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
        var writer = ZipArchiveWriter()
        let repetitive = Data(String(repeating: "abc", count: 1_000).utf8)
        try writer.add(name: "big.txt", contents: repetitive)
        try writer.add(name: "tiny.txt", contents: Data("x".utf8))
        try writer.add(name: "empty.txt", contents: Data())
        let archive = writer.finish()
        #expect(archive.count < repetitive.count)
        let entries = try ZipArchiveReader.entries(of: archive)
        #expect(entries == ["big.txt": repetitive, "tiny.txt": Data("x".utf8), "empty.txt": Data()])
    }
}
