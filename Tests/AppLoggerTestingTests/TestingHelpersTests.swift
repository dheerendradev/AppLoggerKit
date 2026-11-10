import AppLoggerCore
import Testing
@testable import AppLoggerTesting

@Suite("Testing helpers")
struct TestingHelpersTests {
    @Test func capturingLoggerRecordsAndFilters() async {
        let (logger, capture) = AppLogger.capturing(minimumLevel: .debug)
        logger.trace("hidden")
        logger.debug("a", category: "x")
        logger.error("b", category: "y")
        await logger.flush()
        #expect(capture.messages == ["a", "b"])
        #expect(capture.records(at: .error).map(\.message) == ["b"])
        #expect(capture.records(matching: LogQuery(includeCategories: ["x"])).map(\.message) == ["a"])
        #expect(capture.contains(message: "b"))
        capture.removeAll()
        #expect(capture.records.isEmpty)
    }

    @Test func capacityKeepsTheNewestRecords() async {
        let capture = InMemoryLogDestination(capacity: 2)
        let logger = AppLogger(configuration: .init(subsystem: "t", destinations: [capture]))
        for index in 1...5 { logger.info("\(index)") }
        await logger.flush()
        #expect(capture.messages == ["4", "5"])
    }

    @Test func failingDestinationThrows() async {
        let failing = FailingLogDestination(id: "f", failsOnFlush: true)
        let record = LogRecord(level: .info, message: "", subsystem: "", category: "")
        await #expect(throws: FailingLogDestination.Failure.self) { try await failing.write(record) }
        await #expect(throws: FailingLogDestination.Failure.self) { try await failing.flush() }
    }
}
