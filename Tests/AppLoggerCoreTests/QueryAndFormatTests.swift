import Foundation
import Testing
@testable import AppLoggerCore

@Suite("Queries and formatting")
struct QueryAndFormatTests {
    static func record(
        _ level: LogLevel = .info, _ message: String = "m", category: String = "c", subsystem: String = "s",
        at seconds: TimeInterval = 1_000, metadata: LogMetadata = [:], context: [String: String] = [:]
    ) -> LogRecord {
        LogRecord(
            timestamp: Date(timeIntervalSince1970: seconds), level: level, message: message, subsystem: subsystem,
            category: category, metadata: metadata, context: context)
    }

    @Test func emptyQueryMatchesEverything() {
        #expect(LogQuery.all.matches(Self.record()))
    }

    @Test func levelDateCategoryAndSubsystemCriteria() {
        let query = LogQuery(
            minimumLevel: .warning,
            since: Date(timeIntervalSince1970: 100), until: Date(timeIntervalSince1970: 200),
            includeCategories: ["net", "db"], excludeCategories: ["db"], subsystems: ["app"])
        #expect(query.matches(Self.record(.error, category: "net", subsystem: "app", at: 150)))
        #expect(!query.matches(Self.record(.info, category: "net", subsystem: "app", at: 150)))
        #expect(!query.matches(Self.record(.error, category: "net", subsystem: "app", at: 250)))
        #expect(!query.matches(Self.record(.error, category: "db", subsystem: "app", at: 150)))
        #expect(!query.matches(Self.record(.error, category: "ui", subsystem: "app", at: 150)))
        #expect(!query.matches(Self.record(.error, category: "net", subsystem: "ext", at: 150)))
        #expect(LogQuery(levels: [.debug, .error]).matches(Self.record(.debug)))
        #expect(!LogQuery(levels: [.debug, .error]).matches(Self.record(.info)))
    }

    @Test func textMetadataAndContextCriteria() {
        let record = Self.record(
            .info, "Upload failed", metadata: ["file": "photo.jpg", "attempt": 2],
            context: [LogContext.correlationIDKey: "c-9"])
        #expect(LogQuery(text: "UPLOAD").matches(record))
        #expect(LogQuery(text: "photo").matches(record))
        #expect(LogQuery(text: "c-9").matches(record))
        #expect(!LogQuery(text: "download").matches(record))
        #expect(LogQuery(metadata: ["attempt": "2"]).matches(record))
        #expect(!LogQuery(metadata: ["attempt": "3"]).matches(record))
        #expect(LogQuery.correlationID("c-9").matches(record))
        #expect(!LogQuery.correlationID("c-1").matches(record))
    }

    @Test func overlapChecksDateWindows() {
        let query = LogQuery(since: Date(timeIntervalSince1970: 100), until: Date(timeIntervalSince1970: 200))
        #expect(query.overlaps(start: Date(timeIntervalSince1970: 50), end: Date(timeIntervalSince1970: 150)))
        #expect(!query.overlaps(start: Date(timeIntervalSince1970: 10), end: Date(timeIntervalSince1970: 90)))
        #expect(!query.overlaps(start: Date(timeIntervalSince1970: 210), end: Date(timeIntervalSince1970: 300)))
    }

    @Test func textFormatterRendersTheChosenParts() {
        var record = Self.record(
            .warning, "Low battery", category: "power", at: 1_700_000_000.5,
            metadata: ["level": 9], context: ["requestID": "r1"])
        record.error = LogErrorInfo(type: "PowerError", description: "drain", domain: "Power", code: 3)
        record.source = SourceLocation(file: "App/Power.swift", function: "check()", line: 12)
        let utc = TimeZone(identifier: "UTC")!
        #expect(TextLogFormatter(timeZone: utc).format(record)
            == "22:13:20.500 WARN  [power] Low battery {level: 9} (requestID=r1) error: PowerError(Power 3): drain")
        #expect(TextLogFormatter(options: .all, timestampStyle: .iso8601).format(record)
            == "2023-11-14T22:13:20.500Z WARN  [s:power] Low battery {level: 9} (requestID=r1) error: PowerError(Power 3): drain @ App/Power.swift:12 check()")
        #expect(TextLogFormatter(options: [.level]).format(record) == "WARN  Low battery")
    }

    @Test func consoleDestinationWritesFormattedLines() async {
        let lines = Locked<[String]>([])
        let console = ConsoleDestination(
            formatter: TextLogFormatter(options: [.level, .category, .metadata]),
            redactPrivateValues: true,
            output: { line in lines.withLock { $0.append(line) } })
        let logger = AppLogger(configuration: .init(subsystem: "s", minimumLevel: .debug, destinations: [console]))
        logger.debug("Hello", category: "ui", metadata: ["who": .private("ada")])
        await logger.flush()
        #expect(lines.value == [#"DEBUG [ui] Hello {who: "<redacted>"}"#])
    }
}
