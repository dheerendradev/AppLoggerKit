import AppLoggerCore
import Foundation
@testable import AppLoggerFile

func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("AppLoggerKitTests-\(UUID().uuidString)")
}

func record(_ message: String, _ level: LogLevel = .info, category: String = "c", at date: Date = Date(),
            metadata: LogMetadata = [:], sequence: UInt64 = 0) -> LogRecord {
    LogRecord(timestamp: date, sequence: sequence, level: level, message: message, subsystem: "s",
              category: category, metadata: metadata)
}

final class TestClock: Sendable {
    let current = Locked(Date(timeIntervalSince1970: 1_800_000_000))
    var now: @Sendable () -> Date { { [current] in current.value } }
    func advance(_ seconds: TimeInterval) { current.withLock { $0 += seconds } }
}

func makeStore(
    _ directory: URL = temporaryDirectory(),
    clock: TestClock? = nil,
    freeSpace: Int64? = nil,
    configure: (inout FileLogConfiguration) -> Void = { _ in }
) -> FileLogStore {
    var configuration = FileLogConfiguration(directory: directory, protection: .none, minimumFreeSpace: 1024)
    configure(&configuration)
    let fallback: @Sendable () -> Date = { Date() }
    let now = clock?.now ?? fallback
    let space: Int64 = freeSpace ?? Int64.max
    return FileLogStore(configuration: configuration, now: now, availableSpace: { _ in space })
}

func lines(of url: URL) throws -> [String] {
    try String(contentsOf: url, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
        .map(String.init).filter { !$0.isEmpty }
}
