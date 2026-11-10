import AppLoggerCore
import SwiftUI

/// One record in a list: level, time, category and message.
public struct LogRecordRow: View {
    let record: LogRecord

    public init(record: LogRecord) {
        self.record = record
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(record.level.name.uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(record.level.color)
                Text(record.timestamp, format: .dateTime.hour().minute().second())
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(record.category)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(record.message)
                .font(.callout)
                .lineLimit(3)
            if !record.metadata.isEmpty {
                Text(LogValue.dictionary(record.metadata.mapValues(\.value)).displayString)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("logviewer.row")
    }
}

/// Every field of a record, selectable for copying.
public struct LogRecordDetailView: View {
    let record: LogRecord

    public init(record: LogRecord) {
        self.record = record
    }

    public var body: some View {
        List {
            Section {
                Text(record.message).textSelection(.enabled)
            }
            Section("Record") {
                field("Level", record.level.name)
                field("Time", Timestamp.iso8601(record.timestamp))
                field("Subsystem", record.subsystem)
                field("Category", record.category)
                field("Sequence", String(record.sequence))
                field("Source", "\(record.source.file):\(record.source.line)")
                field("Function", record.source.function)
            }
            if !record.metadata.isEmpty {
                Section("Metadata") {
                    ForEach(record.metadata.keys.sorted(), id: \.self) { key in
                        let value = record.metadata[key]!
                        field(
                            value.privacy == .public ? key : "\(key) (\(value.privacy.rawValue))",
                            value.value.displayString)
                    }
                }
            }
            if !record.context.isEmpty {
                Section("Context") {
                    ForEach(record.context.keys.sorted(), id: \.self) { key in
                        field(key, record.context[key]!)
                    }
                }
            }
            if let error = record.error {
                Section("Error") {
                    field("Type", error.type)
                    field("Domain", "\(error.domain) \(error.code)")
                    field("Description", error.description)
                }
            }
        }
        .navigationTitle(record.level.name.capitalized)
    }

    private func field(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.monospaced()).textSelection(.enabled)
        }
    }
}
