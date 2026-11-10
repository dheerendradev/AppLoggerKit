import AppLoggerCore
import Foundation
import OSLog
import Testing
@testable import AppLoggerOSLog

@Suite("OSLog destination")
struct OSLogDestinationTests {
    @Test func levelsMapToOSLogTypes() {
        let expected: [LogLevel: OSLogType] = [
            .trace: .debug, .debug: .debug, .info: .info, .notice: .default,
            .warning: .error, .error: .error, .critical: .fault,
        ]
        for (level, type) in expected { #expect(OSLogDestination.osLogType(for: level) == type) }
    }

    @Test func metadataIsSplitByPrivacy() {
        let record = LogRecord(
            level: .info, message: "m", subsystem: "s", category: "c",
            metadata: ["screen": "home", "user": .private("ada")],
            context: ["requestID": "r1"],
            error: LogErrorInfo(type: "E", description: "bad", domain: "D", code: 2))
        let (publicPart, privatePart) = OSLogDestination.renderMetadata(of: record)
        #expect(publicPart == #" {screen: "home"} (requestID=r1) error: E(D 2): bad"#)
        #expect(privatePart == #" {user: "ada"}"#)
        #expect(OSLogDestination.renderMetadata(of: LogRecord(level: .info, message: "", subsystem: "", category: ""))
            == ("", ""))
    }

    @Test func isImmediateAndUsesDefaults() {
        let destination = OSLogDestination()
        #expect(destination.id == "oslog")
        #expect(destination.minimumLevel == .trace)
        #expect(destination.messagePrivacy == .public)
        #expect((destination as any LogDestination) is any ImmediateLogDestination)
    }

    @Test func recordsReachUnifiedLogging() throws {
        let subsystem = "dev.apploggerkit.tests.\(UUID().uuidString)"
        let logger = AppLogger(configuration: .init(
            subsystem: subsystem, minimumLevel: .trace, destinations: [OSLogDestination(messagePrivacy: .public)]))
        let marker = UUID().uuidString
        logger.notice("unified \(marker)", category: "oslog-test", metadata: ["k": "v"])
        logger.error("second \(marker)", category: "oslog-test")

        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let entries = try store.getEntries(
            at: store.position(date: Date().addingTimeInterval(-60)),
            matching: NSPredicate(format: "subsystem == %@", subsystem))
            .compactMap { $0 as? OSLogEntryLog }
        #expect(entries.map(\.category) == ["oslog-test", "oslog-test"])
        #expect(entries.first?.composedMessage == #"unified \#(marker) {k: "v"}"#)
        #expect(entries.map(\.level) == [.notice, .error])
    }
}
