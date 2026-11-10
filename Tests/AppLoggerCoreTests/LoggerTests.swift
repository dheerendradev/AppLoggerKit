import AppLoggerTesting
import Foundation
import Testing
@testable import AppLoggerCore

@Suite("Logger")
struct LoggerTests {
    @Test func levelsAreOrderedAndNamed() {
        #expect(LogLevel.allCases == [.trace, .debug, .info, .notice, .warning, .error, .critical])
        #expect(LogLevel.trace < .critical)
        #expect(LogLevel(name: "verbose") == .trace)
        #expect(LogLevel(name: "FAULT") == .critical)
        #expect(LogLevel(name: "warn") == .warning)
        #expect(LogLevel(name: "loud") == nil)
    }

    @Test func everyLevelMethodLogsAtItsLevel() async {
        let (logger, capture) = AppLogger.capturing()
        logger.trace("t")
        logger.debug("d")
        logger.info("i")
        logger.notice("n")
        logger.warning("w")
        logger.error("e")
        logger.critical("c")
        await logger.flush()
        #expect(capture.records.map(\.level) == LogLevel.allCases)
        #expect(capture.messages == ["t", "d", "i", "n", "w", "e", "c"])
    }

    @Test func minimumLevelFiltersAndSkipsMessageConstruction() async {
        let (logger, capture) = AppLogger.capturing(minimumLevel: .warning)
        let evaluated = Locked(0)
        func expensive() -> String {
            evaluated.withLock { $0 += 1 }
            return "built"
        }
        func metadata() -> LogMetadata {
            evaluated.withLock { $0 += 1 }
            return ["k": 1]
        }
        logger.debug(expensive(), metadata: metadata())
        logger.info(expensive())
        #expect(evaluated.value == 0)
        logger.error(expensive(), metadata: metadata())
        #expect(evaluated.value == 2)
        await logger.flush()
        #expect(capture.messages == ["built"])
        #expect(!logger.isEnabled(.info))
        #expect(logger.isEnabled(.warning))
    }

    @Test func categoryLevelsOverrideTheGlobalMinimum() async {
        let capture = InMemoryLogDestination()
        let logger = AppLogger(configuration: .init(
            subsystem: "test", minimumLevel: .warning,
            categoryLevels: ["network": .debug, "noisy": .critical], destinations: [capture]))
        logger.debug("network detail", category: "network")
        logger.debug("ignored", category: "ui")
        logger.error("ignored too", category: "noisy")
        logger.critical("kept", category: "noisy")
        await logger.flush()
        #expect(capture.messages == ["network detail", "kept"])
    }

    @Test func destinationLevelsApplyPerDestination() async {
        let everything = InMemoryLogDestination(id: "all")
        let errors = InMemoryLogDestination(id: "errors", minimumLevel: .error)
        let logger = AppLogger(configuration: .init(
            subsystem: "test", minimumLevel: .trace, destinations: [everything, errors]))
        logger.info("info")
        logger.error("error")
        await logger.flush()
        #expect(everything.messages == ["info", "error"])
        #expect(errors.messages == ["error"])
    }

    @Test func levelsChangeAtRuntimeWithoutChangingCallSites() async {
        let (logger, capture) = AppLogger.capturing(minimumLevel: .info)
        logger.debug("before")
        logger.updateLevels { $0.minimum = .debug }
        logger.debug("after")
        logger.scoped(category: "db").updateLevels { $0.categories["db"] = .error }
        logger.info("db info", category: "db")
        await logger.flush()
        #expect(capture.messages == ["after"])
        #expect(logger.levels.threshold(for: "db") == .error)
    }

    @Test func recordsCaptureStructuredFields() async throws {
        let (logger, capture) = AppLogger.capturing(subsystem: "com.example.app")
        struct Boom: Error {}
        logger.error("Unable to load profile", category: "profile",
                     metadata: ["feature": "profile", "attempt": 2], error: Boom())
        let line = #line - 2
        await logger.flush()
        let record = try #require(capture.records.first)
        #expect(record.subsystem == "com.example.app")
        #expect(record.category == "profile")
        #expect(record.level == .error)
        #expect(record.metadata["feature"]?.value == "profile")
        #expect(record.metadata["attempt"]?.value == 2)
        #expect(record.source.file == "AppLoggerCoreTests/LoggerTests.swift")
        #expect(record.source.line == line)
        #expect(record.source.function.hasPrefix("recordsCaptureStructuredFields"))
        #expect(record.error?.type.hasSuffix("Boom") == true)
        #expect(record.schema == LogRecord.schemaVersion)
        #expect(record.sequence == 1)
    }

    @Test func scopedLoggersShareDestinationsAndMergeMetadata() async {
        let (logger, capture) = AppLogger.capturing()
        let scoped = logger.scoped(category: "checkout", metadata: ["flow": "express", "step": 1])
        scoped.info("Paid", metadata: ["step": 3])
        logger.info("Root")
        await logger.flush()
        #expect(capture.records[0].category == "checkout")
        #expect(capture.records[0].metadata == ["flow": "express", "step": 3])
        #expect(capture.records[1].category == "default")
        #expect(capture.records[1].metadata.isEmpty)
    }

    @Test func fanOutDeliversTheSameRecordToEveryDestination() async {
        let first = InMemoryLogDestination(id: "a")
        let second = InMemoryLogDestination(id: "b")
        let logger = AppLogger(configuration: .init(subsystem: "t", destinations: [first, second]))
        logger.notice("hello")
        await logger.flush()
        #expect(first.records == second.records)
        #expect(first.records.count == 1)
    }

    @Test func failingDestinationsAreIsolatedAndReported() async {
        let capture = InMemoryLogDestination()
        let failures = Locked<[DestinationFailure]>([])
        let logger = AppLogger(configuration: .init(
            subsystem: "t",
            destinations: [FailingLogDestination(failsOnFlush: true), capture],
            onDestinationError: { failure in failures.withLock { $0.append(failure) } }))
        logger.info("one")
        logger.info("two")
        await logger.flush()
        #expect(capture.messages == ["one", "two"])
        let diagnostics = logger.diagnostics()
        #expect(diagnostics.destinationFailures["failing"] == 3)  // two writes and one flush
        #expect(diagnostics.lastFailure?.message == "failing failed to flush")
        #expect(failures.value.count == 3)
        #expect(diagnostics.recordsDispatched == 2)
    }

    @Test func concurrentLoggingKeepsPerTaskOrderAndUniqueSequence() async {
        let (logger, capture) = AppLogger.capturing()
        await withTaskGroup(of: Void.self) { group in
            for task in 0..<8 {
                group.addTask {
                    for index in 0..<250 { logger.info("\(task)-\(index)", metadata: ["task": .public(task)]) }
                }
            }
        }
        await logger.flush()
        let records = capture.records
        #expect(records.count == 2000)
        #expect(records.map(\.sequence) == Array(1...2000))
        for task in 0..<8 {
            let messages = records.filter { $0.metadata["task"]?.value == .int(task) }.map(\.message)
            #expect(messages == (0..<250).map { "\(task)-\($0)" })
        }
    }

    @Test func fullQueueDropsNewRecordsAndCountsThem() async {
        let gate = GateDestination()
        let logger = AppLogger(configuration: .init(subsystem: "t", destinations: [gate], queueCapacity: 4))
        logger.info("first")  // Taken by the worker, which then blocks on the gate.
        await gate.waitUntilBlocked()
        for index in 0..<10 { logger.info("queued \(index)") }
        let diagnostics = logger.diagnostics()
        #expect(diagnostics.recordsDispatched == 11)
        #expect(diagnostics.recordsDropped == 6)
        gate.open()
        await logger.flush()
        #expect(gate.messages.value == ["first", "queued 0", "queued 1", "queued 2", "queued 3"])
    }

    @Test func immediateDestinationsRunOnTheCallingThread() {
        let immediate = ImmediateCapture()
        let logger = AppLogger(configuration: .init(subsystem: "t", destinations: [immediate]))
        logger.warning("now")
        #expect(immediate.messages.value == ["now"])  // No flush needed.
    }

    @Test func disabledLoggerDoesNothing() async {
        let evaluated = Locked(false)
        AppLogger.disabled.critical({ evaluated.withLock { $0 = true }; return "x" }())
        #expect(!evaluated.value)
        #expect(!AppLogger.disabled.isEnabled(.critical))
        await AppLogger.disabled.flush()

        let capture = InMemoryLogDestination()
        let off = AppLogger(configuration: .init(subsystem: "t", destinations: [capture], isEnabled: false))
        off.critical("x")
        await off.flush()
        #expect(capture.records.isEmpty)
    }

    @Test func shutdownFlushesThenDropsLaterRecords() async {
        let (logger, capture) = AppLogger.capturing()
        logger.info("kept")
        await logger.shutdown()
        logger.info("dropped")
        await logger.flush()  // Returns immediately after shutdown.
        #expect(capture.messages == ["kept"])
        #expect(logger.diagnostics().recordsDropped == 1)
    }

    @Test(arguments: LoggerConfiguration.Environment.allCases)
    func presets(environment: LoggerConfiguration.Environment) {
        let config = LoggerConfiguration.preset(environment, subsystem: "s", destinations: [])
        switch environment {
        case .development:
            #expect(config.levels.minimum == .trace)
            #expect(config.redactor.privateValues == .keep)
        case .staging:
            #expect(config.levels.minimum == .debug)
        case .production:
            #expect(config.levels.minimum == .info)
            #expect(config.redactor.privateValues == .redact)
        }
    }

    @Test func contextIsAttachedAndScoped() async throws {
        let (logger, capture) = AppLogger.capturing()
        await LogContext.withCorrelationID("abc") {
            logger.info("outer")
            await LogContext.with([LogContext.requestIDKey: "r1"]) {
                logger.info("inner")
                await Task { logger.info("child task") }.value
                await Task.detached { logger.info("detached") }.value
            }
        }
        logger.info("outside")
        await logger.flush()
        let byMessage = Dictionary(uniqueKeysWithValues: capture.records.map { ($0.message, $0.context) })
        #expect(byMessage["outer"] == ["correlationID": "abc"])
        #expect(byMessage["inner"] == ["correlationID": "abc", "requestID": "r1"])
        #expect(byMessage["child task"] == ["correlationID": "abc", "requestID": "r1"])
        #expect(byMessage["detached"] == [:])
        #expect(byMessage["outside"] == [:])
        #expect(capture.records.first?.correlationID == "abc")
    }
}

/// Blocks the logger's worker until `open()` is called.
final class GateDestination: LogDestination {
    let id = "gate"
    let messages = Locked<[String]>([])
    private let state = Locked<(blocked: Bool, waiter: CheckedContinuation<Void, Never>?)>((false, nil))
    private let isOpen = Locked(false)

    func write(_ record: LogRecord) async throws {
        messages.withLock { $0.append(record.message) }
        while !isOpen.value {
            state.withLock { $0.blocked = true }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    func waitUntilBlocked() async {
        while !state.value.blocked { try? await Task.sleep(nanoseconds: 1_000_000) }
    }

    func open() { isOpen.withLock { $0 = true } }
}

final class ImmediateCapture: ImmediateLogDestination {
    let id = "immediate"
    let messages = Locked<[String]>([])
    func writeImmediately(_ record: LogRecord) { messages.withLock { $0.append(record.message) } }
}
