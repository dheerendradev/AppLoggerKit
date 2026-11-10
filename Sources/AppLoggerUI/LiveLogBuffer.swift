import AppLoggerCore
import SwiftUI

/// Keeps the newest records in memory for an in-app debug console.
///
/// Add `buffer.destination` to the logger's destinations and show `LiveLogConsole(buffer:)`
/// in a debug menu. For development builds; production apps usually leave it out.
@MainActor
public final class LiveLogBuffer: ObservableObject {
    @Published public private(set) var records: [LogRecord] = []
    public let capacity: Int

    public init(capacity: Int = 1000) {
        self.capacity = max(1, capacity)
    }

    /// A destination feeding this buffer.
    public nonisolated func destination(minimumLevel: LogLevel = .trace) -> any LogDestination {
        LiveLogDestination(buffer: self, minimumLevel: minimumLevel)
    }

    public func append(_ record: LogRecord) {
        records.append(record)
        if records.count > capacity { records.removeFirst(records.count - capacity) }
    }

    public func clear() {
        records.removeAll()
    }
}

private struct LiveLogDestination: LogDestination {
    let buffer: LiveLogBuffer
    let minimumLevel: LogLevel
    var id: String { "live" }

    func write(_ record: LogRecord) async throws {
        await buffer.append(record)
    }
}

/// Live records from a `LiveLogBuffer`, newest first.
public struct LiveLogConsole: View {
    @ObservedObject var buffer: LiveLogBuffer
    @State private var minimumLevel = LogLevel.trace

    public init(buffer: LiveLogBuffer) {
        self.buffer = buffer
    }

    public var body: some View {
        List(buffer.records.reversed().filter { $0.level >= minimumLevel }) { record in
            LogRecordRow(record: record)
        }
        .navigationTitle("Live Logs")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Picker("Minimum level", selection: $minimumLevel) {
                    ForEach(LogLevel.allCases, id: \.self) { Text($0.name.capitalized).tag($0) }
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("Clear", role: .destructive) { buffer.clear() }
            }
        }
    }
}
