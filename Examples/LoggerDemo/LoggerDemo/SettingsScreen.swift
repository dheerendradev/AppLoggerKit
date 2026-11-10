import AppLoggerCore
import AppLoggerFile
import AppLoggerUI
import SwiftUI

/// Runtime levels, storage use, cleanup and export.
struct SettingsScreen: View {
    @Environment(\.appLogger) private var logger
    @EnvironmentObject private var services: AppServices
    @State private var minimumLevel = LogLevel.debug
    @State private var usage: LogStorageUsage?
    @State private var diagnostics = LoggerDiagnostics()
    @State private var exportLevel = LogLevel.trace

    var body: some View {
        Form {
            Section("Minimum level") {
                Picker("Minimum level", selection: $minimumLevel) {
                    ForEach([LogLevel.debug, .info, .warning, .error], id: \.self) { level in
                        Text(level.name.capitalized).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.level")
                .onChange(of: minimumLevel) { level in
                    logger.updateLevels { $0.minimum = level }
                }
            }

            Section("Storage") {
                LabeledContent("Log files", value: usageText)
                    .accessibilityIdentifier("storage.usage")
                LabeledContent("Dispatched", value: "\(diagnostics.recordsDispatched)")
                LabeledContent("Dropped", value: "\(diagnostics.recordsDropped)")
                Button("Start new file") { Task { try? await services.file.store.rotate(); await refresh() } }
                    .accessibilityIdentifier("storage.rotate")
                Button("Apply retention") {
                    Task { _ = try? await services.file.store.enforceRetention(); await refresh() }
                }
                Button("Delete all logs", role: .destructive) {
                    Task { try? await services.file.store.deleteAll(); await refresh() }
                }
                .accessibilityIdentifier("storage.deleteAll")
            }

            Section {
                Picker("Export from level", selection: $exportLevel) {
                    ForEach(LogLevel.allCases, id: \.self) { Text($0.name.capitalized).tag($0) }
                }
                LogExportButton(
                    exporter: LogExporter(store: services.file.store),
                    request: LogExportRequest(
                        format: .zip, query: LogQuery(minimumLevel: exportLevel), note: "Support reference DEMO-1"))
            } header: {
                Text("Export")
            } footer: {
                Text("Exports are redacted: private values, sensitive keys and credential patterns are replaced.")
            }
        }
        .navigationTitle("Settings")
        .task { await refresh() }
        .refreshable { await refresh() }
        .onAppear { minimumLevel = logger.levels.minimum }
    }

    private var usageText: String {
        guard let usage else { return "…" }
        let size = ByteCountFormatter.string(fromByteCount: Int64(usage.totalBytes), countStyle: .file)
        return "\(usage.fileCount) files, \(size)"
    }

    private func refresh() async {
        await logger.flush()
        usage = try? await services.file.store.storageUsage()
        diagnostics = logger.diagnostics()
    }
}
