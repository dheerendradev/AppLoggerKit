import AppLoggerCore
import AppLoggerFile
import AppLoggerOSLog
import Foundation

// Measures the cost of a log call on the calling thread, then the time until every record is
// written (`flush`). Each scenario logs `count` records with two metadata values, in a burst.
// The queue is sized to hold the whole burst, so "total" measures throughput rather than drops.

let count = Int(CommandLine.arguments.dropFirst().first ?? "") ?? 100_000
let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AppLoggerBenchmarks-\(UUID())")
defer { try? FileManager.default.removeItem(at: directory) }

struct Discard: LogDestination {
    let id = "discard"
    func write(_ record: LogRecord) async throws {}
}

func fileDestination(_ name: String) -> FileLogDestination {
    FileLogDestination(configuration: FileLogConfiguration(
        directory: directory.appendingPathComponent(name),
        rotation: .init(maxFileSize: 10 * 1024 * 1024, interval: nil),
        retention: .unlimited,
        bufferSize: 64 * 1024))
}

let scenarios: [(String, LoggerConfiguration)] = [
    ("disabled (below minimum level)",
     LoggerConfiguration(subsystem: "bench", minimumLevel: .error, destinations: [Discard()], queueCapacity: count)),
    ("queued no-op destination",
     LoggerConfiguration(subsystem: "bench", minimumLevel: .info, destinations: [Discard()], queueCapacity: count)),
    ("OSLog only",
     LoggerConfiguration(subsystem: "bench", minimumLevel: .info, destinations: [OSLogDestination()], queueCapacity: count)),
    ("file only (64 KB buffer)",
     LoggerConfiguration(
        subsystem: "bench", minimumLevel: .info, destinations: [fileDestination("file")], queueCapacity: count)),
    ("OSLog + file + no-op",
     LoggerConfiguration(
        subsystem: "bench", minimumLevel: .info,
        destinations: [OSLogDestination(), fileDestination("multi"), Discard()], queueCapacity: count)),
]

func nanoseconds(_ start: ContinuousClock.Instant) -> Double {
    let duration = ContinuousClock.now - start
    return Double(duration.components.seconds) * 1e9 + Double(duration.components.attoseconds) / 1e9
}

print("AppLoggerKit benchmarks, \(count) records per scenario\n")
print("scenario".padding(toLength: 34, withPad: " ", startingAt: 0), "call (ns/record)", "  total incl. flush (ns/record)")
for (name, configuration) in scenarios {
    let logger = AppLogger(configuration: configuration)
    let start = ContinuousClock.now
    for index in 0..<count {
        logger.info("Benchmark record \(index)", category: "bench", metadata: ["index": .public(index), "phase": "run"])
    }
    let callCost = nanoseconds(start) / Double(count)
    await logger.flush()
    let total = nanoseconds(start) / Double(count)
    let dropped = logger.diagnostics().recordsDropped
    print(
        name.padding(toLength: 34, withPad: " ", startingAt: 0),
        String(format: "%16.0f", callCost),
        String(format: "%32.0f", total),
        dropped > 0 ? "  (\(dropped) dropped)" : "")
}
