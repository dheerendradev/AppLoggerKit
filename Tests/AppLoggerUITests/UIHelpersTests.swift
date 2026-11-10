import AppLoggerCore
import AppLoggerFile
import SwiftUI
import Testing
@testable import AppLoggerUI

@Suite("UI helpers")
@MainActor
struct UIHelpersTests {
    @Test func liveBufferReceivesRecordsAndKeepsTheNewest() async {
        let buffer = LiveLogBuffer(capacity: 3)
        let logger = AppLogger(configuration: .init(subsystem: "s", destinations: [buffer.destination()]))
        for index in 1...5 { logger.info("\(index)") }
        await logger.flush()
        #expect(buffer.records.map(\.message) == ["3", "4", "5"])
        buffer.clear()
        #expect(buffer.records.isEmpty)
    }

    @Test func environmentDefaultsToADisabledLogger() {
        let values = EnvironmentValues()
        #expect(!values.appLogger.isEnabled(.critical))
        var custom = EnvironmentValues()
        let (logger, _) = (AppLogger(configuration: .init(subsystem: "env", destinations: [buffer()])), ())
        custom.appLogger = logger
        #expect(custom.appLogger.subsystem == "env")
    }

    @Test func viewsBuildForEveryLevel() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        _ = LogViewer(reader: LogReader(directory: directory)).body
        for level in LogLevel.allCases {
            let record = LogRecord(level: level, message: "m", subsystem: "s", category: "c", metadata: ["k": 1])
            _ = LogRecordRow(record: record).body
            _ = LogRecordDetailView(record: record).body
        }
    }

    private func buffer() -> any LogDestination { LiveLogBuffer().destination() }
}
