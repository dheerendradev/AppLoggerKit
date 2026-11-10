import AppLoggerCore
import AppLoggerTesting
import Foundation
import Testing
@testable import AppLoggerFile

@Suite("File store")
struct FileStoreTests {
    @Test func loggerWritesJSONLinesThroughTheDestination() async throws {
        let store = makeStore()
        let logger = AppLogger(configuration: .init(
            subsystem: "com.example", minimumLevel: .debug, destinations: [FileLogDestination(store: store)]))
        logger.debug("one", metadata: ["n": 1])
        logger.info("two")
        logger.error("three")
        await logger.flush()

        let files = try await store.files()
        #expect(files.count == 1)
        #expect(files[0].isActive)
        #expect(files[0].name.hasPrefix("log-") && files[0].name.hasSuffix(".jsonl"))
        let decoded = try lines(of: files[0].url).map { try JSONDecoder().decode(LogRecord.self, from: Data($0.utf8)) }
        #expect(decoded.map(\.message) == ["one", "two", "three"])
        #expect(decoded.map(\.sequence) == [1, 2, 3])
        #expect(decoded[0].metadata["n"]?.value == 1)
    }

    @Test func privateValuesAreRedactedBeforeWriting() async throws {
        let store = makeStore()
        try await store.append(record("Signed in", metadata: ["user": .private("Ada Lovelace"), "plan": "pro"]))
        let text = try String(contentsOf: try #require(await store.activeFileURL), encoding: .utf8)
        #expect(!text.contains("Lovelace"))
        #expect(text.contains(#""user":"<redacted>""#))
        #expect(text.contains(#""plan":"pro""#))
        #expect(text.contains(#""privacy":{"user":"private"}"#))
    }

    @Test func rotatesBySize() async throws {
        let store = makeStore { $0.rotation = .init(maxFileSize: 1_000, interval: nil); $0.retention = .unlimited }
        for index in 0..<40 { try await store.append(record("message \(index)")) }
        let files = try await store.files()
        #expect(files.count > 5)
        #expect(files.allSatisfy { $0.byteCount <= 1_000 })
        #expect(files.filter(\.isActive).count == 1)
        #expect(files.last?.isActive == true)
        let messages = try await LogReader(store: store).tail(limit: 100).map(\.message)
        #expect(messages == (0..<40).map { "message \($0)" })
    }

    @Test func rotatesByInterval() async throws {
        let clock = TestClock()
        let store = makeStore(clock: clock) {
            $0.rotation = .init(maxFileSize: nil, interval: 3_600)
            $0.retention = .unlimited  // Files carry real modification dates, far from the test clock.
        }
        try await store.append(record("a"))
        clock.advance(1_800)
        try await store.append(record("b"))
        clock.advance(1_800)
        try await store.append(record("c"))
        let files = try await store.files()
        #expect(files.count == 2)
        #expect(files[1].createdAt == clock.current.value)
    }

    @Test func manualRotationStartsANewFile() async throws {
        let store = makeStore()
        try await store.append(record("a"))
        try await store.rotate()
        try await store.append(record("b"))
        #expect(try await store.files().count == 2)
    }

    @Test func retentionLimitsFileCountAndKeepsTheActiveFile() async throws {
        let store = makeStore {
            $0.rotation = .init(maxFileSize: 300, interval: nil)
            $0.retention = .init(maxFileCount: 3, maxTotalBytes: nil, maxAge: nil)
        }
        for index in 0..<30 { try await store.append(record("retained \(index)")) }
        let files = try await store.files()
        #expect(files.count == 3)
        #expect(files.last?.isActive == true)
        let newest = try await LogReader(store: store).tail(limit: 1)
        #expect(newest.map(\.message) == ["retained 29"])
    }

    @Test func retentionLimitsTotalBytes() async throws {
        let store = makeStore {
            $0.rotation = .init(maxFileSize: 500, interval: nil)
            $0.retention = .init(maxFileCount: nil, maxTotalBytes: 1_500, maxAge: nil)
        }
        for index in 0..<40 { try await store.append(record("bytes \(index)")) }
        let usage = try await store.storageUsage()
        #expect(usage.totalBytes <= 1_500)
        #expect(usage.fileCount >= 2)
    }

    @Test func retentionDeletesExpiredFilesButNeverTheActiveOne() async throws {
        let store = makeStore { $0.retention = .init(maxFileCount: nil, maxTotalBytes: nil, maxAge: 86_400) }
        try await store.append(record("old"))
        try await store.rotate()
        try await store.append(record("current"))
        let old = Date().addingTimeInterval(-3 * 86_400)
        for file in try await store.files() {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.url.path)
        }
        let deleted = try await store.enforceRetention()
        #expect(deleted.count == 1)
        let remaining = try await store.files()
        #expect(remaining.count == 1)
        #expect(remaining[0].isActive)
        #expect(try await LogReader(store: store).tail().map(\.message) == ["current"])
    }

    @Test func reopeningAppendsToTheLatestFile() async throws {
        let directory = temporaryDirectory()
        let first = makeStore(directory)
        try await first.append(record("first run"))
        try await first.close()

        let second = makeStore(directory)
        try await second.append(record("second run"))
        let files = try await second.files()
        #expect(files.count == 1)
        #expect(try lines(of: files[0].url).count == 2)

        let fresh = makeStore(directory) { $0.openingBehavior = .startNewFile }
        try await fresh.append(record("third run"))
        #expect(try await fresh.files().count == 2)
    }

    @Test func partialLinesFromACrashAreIsolated() async throws {
        let directory = temporaryDirectory()
        let first = makeStore(directory)
        try await first.append(record("complete"))
        try await first.close()
        let url = try #require(try await first.files().first?.url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"schema":1,"id":"trunc"#.utf8))
        try handle.close()

        let reader = LogReader(directory: directory)
        #expect(try await reader.tail().map(\.message) == ["complete"])  // Unterminated line is ignored.

        let second = makeStore(directory)
        try await second.append(record("after restart"))
        let page = try await LogReader(store: second).page()
        #expect(page.records.map(\.message) == ["complete", "after restart"])
        #expect(page.malformedLineCount == 1)
    }

    @Test func bufferedRecordsReachDiskOnFlush() async throws {
        let store = makeStore { $0.bufferSize = 64 * 1024 }
        try await store.append(record("buffered"))
        let url = try #require(await store.activeFileURL)
        #expect(try Data(contentsOf: url).isEmpty)
        try await store.flush()
        #expect(try lines(of: url).count == 1)
    }

    @Test func lowStorageRejectsRecordsAndIsReported() async throws {
        let store = makeStore(freeSpace: 512)
        await #expect(throws: FileLogError.insufficientStorage(availableBytes: 512, requiredBytes: 1024)) {
            try await store.append(record("no room"))
        }
        let logger = AppLogger(configuration: .init(subsystem: "s", destinations: [FileLogDestination(store: store)]))
        logger.info("still no room")
        await logger.flush()
        #expect(logger.diagnostics().destinationFailures["file"] == 1)
        #expect(try await store.files().isEmpty)
    }

    @Test func unavailableDirectoryFailsWithoutCrashing() async throws {
        let blocker = temporaryDirectory()
        try Data("not a directory".utf8).write(to: blocker)
        let store = makeStore(blocker.appendingPathComponent("Logs"))
        await #expect(throws: FileLogError.self) { try await store.append(record("x")) }
        let capture = InMemoryLogDestination()
        let logger = AppLogger(configuration: .init(
            subsystem: "s", destinations: [FileLogDestination(store: store), capture]))
        logger.error("other destinations still work")
        await logger.flush()
        #expect(capture.messages == ["other destinations still work"])
        #expect(logger.diagnostics().destinationFailures["file"] == 1)
    }

    @Test func recreatesAFileDeletedFromOutside() async throws {
        let store = makeStore()
        try await store.append(record("before"))
        try FileManager.default.removeItem(at: store.configuration.directory)
        for index in 0..<FileLogStore.checkInterval { try await store.append(record("after \(index)")) }
        let files = try await store.files()
        #expect(files.count == 1)
        #expect(try lines(of: files[0].url).count >= 1)
    }

    @Test func concurrentLoggingIsCompleteAndOrdered() async throws {
        let store = makeStore { $0.rotation = .init(maxFileSize: 16 * 1024, interval: nil); $0.retention = .unlimited }
        let logger = AppLogger(configuration: .init(subsystem: "s", destinations: [FileLogDestination(store: store)]))
        await withTaskGroup(of: Void.self) { group in
            for task in 0..<8 {
                group.addTask { for index in 0..<200 { logger.info("t\(task) #\(index)") } }
            }
            // Cleanup and reads run while writes are in flight.
            group.addTask { for _ in 0..<5 { _ = try? await store.enforceRetention() } }
            group.addTask { for _ in 0..<5 { _ = try? await LogReader(store: store).statistics() } }
        }
        await logger.flush()
        let records = try await LogReader(store: store).tail(limit: 5_000)
        #expect(records.count == 1_600)
        #expect(records.map(\.sequence) == Array(1...1_600))
        #expect(try await store.files().count > 1)
    }

    @Test func storageUsageAndDeleteAll() async throws {
        let store = makeStore { $0.rotation = .init(maxFileSize: 200, interval: nil) }
        for index in 0..<10 { try await store.append(record("usage \(index)")) }
        let usage = try await store.storageUsage()
        #expect(usage.fileCount > 1)
        #expect(usage.totalBytes > 0)
        #expect(usage.oldestFileDate != nil)
        try await store.deleteAll()
        #expect(try await store.storageUsage().fileCount == 0)
        try await store.append(record("fresh start"))
        #expect(try await LogReader(store: store).tail().map(\.message) == ["fresh start"])
    }

    @Test func deleteFilesOlderThanADate() async throws {
        let store = makeStore()
        try await store.append(record("a"))
        try await store.rotate()
        try await store.append(record("b"))
        let deleted = try await store.deleteFiles(olderThan: Date().addingTimeInterval(60))
        #expect(deleted.count == 1)  // The active file stays.
        #expect(try await store.files().count == 1)
    }

    // The simulator writes to the Mac's file system, which has no Data Protection classes.
    #if os(iOS) && !targetEnvironment(simulator)
        @Test func newFilesUseTheConfiguredProtection() async throws {
            let store = makeStore { $0.protection = .completeUntilFirstUserAuthentication }
            try await store.append(record("protected"))
            let url = try #require(await store.activeFileURL)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            #expect(attributes[.protectionKey] as? FileProtectionType == .completeUntilFirstUserAuthentication)
        }
    #endif

    @Test func defaultConfigurationIsSafe() {
        let configuration = FileLogConfiguration.default
        #expect(configuration.directory.path.hasSuffix("AppLoggerKit/Logs"))
        #expect(configuration.redactor.privateValues == .redact)
        #expect(configuration.excludeFromBackup)
        #expect(configuration.retention == .default)
    }
}
