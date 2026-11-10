import AppLoggerCore
import AppLoggerFile
import SwiftUI

/// A searchable list of stored log records, newest first, with a level filter and export.
///
/// Embed it in a `NavigationStack`. It reads the newest `limit` matching records, streaming
/// through the files rather than loading them whole.
///
/// ```swift
/// NavigationStack { LogViewer(store: fileDestination.store) }
/// ```
public struct LogViewer: View {
    let reader: LogReader
    let exporter: LogExporter?
    let limit: Int

    @State private var records: [LogRecord] = []
    @State private var minimumLevel = LogLevel.trace
    @State private var searchText = ""
    @State private var errorMessage: String?
    @State private var hasLoaded = false

    public init(reader: LogReader, exporter: LogExporter? = nil, limit: Int = 500) {
        self.reader = reader
        self.exporter = exporter
        self.limit = limit
    }

    public init(store: FileLogStore, limit: Int = 500) {
        self.init(reader: LogReader(store: store), exporter: LogExporter(store: store), limit: limit)
    }

    private var query: LogQuery {
        LogQuery(minimumLevel: minimumLevel, text: searchText.isEmpty ? nil : searchText)
    }

    public var body: some View {
        List {
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            } else if hasLoaded, records.isEmpty {
                Text("No log records").foregroundStyle(.secondary)
                    .accessibilityIdentifier("logviewer.empty")
            }
            ForEach(records.reversed()) { record in
                NavigationLink {
                    LogRecordDetailView(record: record)
                } label: {
                    LogRecordRow(record: record)
                }
            }
        }
        .searchable(text: $searchText, prompt: "Search messages and metadata")
        .navigationTitle("Logs")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Minimum level", selection: $minimumLevel) {
                        ForEach(LogLevel.allCases, id: \.self) { level in
                            Text(level.name.capitalized).tag(level)
                        }
                    }
                } label: {
                    Label("Level", systemImage: "line.3.horizontal.decrease.circle")
                }
                .accessibilityIdentifier("logviewer.level")
            }
            if let exporter {
                ToolbarItem(placement: .secondaryAction) {
                    LogExportButton(exporter: exporter, request: LogExportRequest(query: query))
                }
            }
        }
        .task(id: query) {
            if hasLoaded { try? await Task.sleep(nanoseconds: 250_000_000) }  // Debounce typing.
            guard !Task.isCancelled else { return }
            await load()
        }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            records = try await reader.tail(matching: query, limit: limit)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        hasLoaded = true
    }
}
