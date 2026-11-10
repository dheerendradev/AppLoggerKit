import AppLoggerCore
import AppLoggerFile
import AppLoggerOSLog
import AppLoggerUI
import SwiftUI

/// Builds the logger once at launch: console and OSLog for live output, a file for diagnostics,
/// and a live buffer for the in-app console.
@MainActor
final class AppServices: ObservableObject {
    let logger: AppLogger
    let file: FileLogDestination
    let live = LiveLogBuffer(capacity: 500)

    init() {
        let isUITesting = ProcessInfo.processInfo.arguments.contains("-uiTesting")
        var fileConfiguration = FileLogConfiguration.default
        fileConfiguration.rotation = .init(maxFileSize: 256 * 1024, interval: 24 * 60 * 60)
        if isUITesting {
            // A fresh directory per launch keeps UI tests independent.
            fileConfiguration.directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("LoggerDemoUITests-\(UUID().uuidString)")
        }
        file = FileLogDestination(configuration: fileConfiguration)

        #if DEBUG
            let environment = LoggerConfiguration.Environment.development
        #else
            let environment = LoggerConfiguration.Environment.production
        #endif
        var configuration = LoggerConfiguration.preset(
            environment,
            subsystem: Bundle.main.bundleIdentifier ?? "dev.apploggerkit.demo",
            destinations: [ConsoleDestination(), OSLogDestination(), file, live.destination()])
        configuration.defaultCategory = "app"
        if isUITesting { configuration.levels.minimum = .debug }
        logger = AppLogger(configuration: configuration)
    }
}

@main
struct LoggerDemoApp: App {
    @StateObject private var services = AppServices()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TabView {
                NavigationStack { LogScreen() }
                    .tabItem { Label("Log", systemImage: "square.and.pencil") }
                NavigationStack { LogViewer(store: services.file.store) }
                    .tabItem { Label("Viewer", systemImage: "list.bullet.rectangle") }
                NavigationStack { SettingsScreen() }
                    .tabItem { Label("Settings", systemImage: "gearshape") }
            }
            .environmentObject(services)
            .appLogger(services.logger)
            .task { services.logger.notice("Application launched", category: "lifecycle") }
        }
        .onChange(of: scenePhase) { phase in
            // Persist buffered records before the app may be suspended.
            if phase == .background { Task { await services.logger.flush() } }
        }
    }
}
