import AppLoggerCore
import AppLoggerFile
import SwiftUI

/// Exports logs, then offers them with `ShareLink`.
///
/// The first tap runs the export off the main actor; the button then turns into a share link
/// for the file. Changing the request's query resets it.
public struct LogExportButton: View {
    private enum Phase {
        case idle
        case exporting
        case ready(LogExport)
        case failed(String)
    }

    let exporter: LogExporter
    let request: LogExportRequest
    let title: LocalizedStringKey
    @State private var phase = Phase.idle

    public init(_ title: LocalizedStringKey = "Export Logs", exporter: LogExporter, request: LogExportRequest = .init()) {
        self.title = title
        self.exporter = exporter
        self.request = request
    }

    public var body: some View {
        // A real container: modifiers on a `Group` apply to each child, so the reset task would
        // rerun every time the phase swapped the child view.
        VStack(alignment: .leading) {
            switch phase {
            case .idle:
                exportButton
            case .failed(let message):
                VStack(alignment: .leading, spacing: 4) {
                    exportButton
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("logs.exportError")
                }
            case .exporting:
                ProgressView()
                    .accessibilityIdentifier("logs.exporting")
            case .ready(let export):
                ShareLink(item: export.url) {
                    Label("Share \(export.recordCount) records", systemImage: "square.and.arrow.up.on.square")
                }
                .accessibilityIdentifier("logs.share")
            }
        }
        .task(id: request.query) { phase = .idle }
    }

    private var exportButton: some View {
        Button {
            Task { await export() }
        } label: {
            Label(title, systemImage: "square.and.arrow.up")
        }
        .accessibilityIdentifier("logs.export")
    }

    private func export() async {
        phase = .exporting
        do {
            phase = .ready(try await exporter.export(request))
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}
