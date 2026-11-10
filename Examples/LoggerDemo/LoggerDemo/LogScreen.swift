import AppLoggerCore
import AppLoggerUI
import SwiftUI

/// Buttons that log typical events, to try levels, metadata, privacy and context.
struct LogScreen: View {
    @Environment(\.appLogger) private var logger
    @EnvironmentObject private var services: AppServices
    @State private var lastAction = "Nothing logged yet"

    var body: some View {
        List {
            Section("Levels") {
                action("Info: open dashboard", id: "log.info") {
                    logger.info("User opened the dashboard", category: "navigation", metadata: ["screen": "dashboard"])
                }
                action("Warning: slow response", id: "log.warning") {
                    logger.warning("Slow response", category: "network", metadata: ["durationMs": 2350])
                }
                action("Error with underlying error", id: "log.error") {
                    let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut,
                                        userInfo: [NSLocalizedDescriptionKey: "The request timed out."])
                    logger.error("Unable to load profile", category: "profile",
                                 metadata: ["feature": "profile", "attempt": 2], error: error)
                }
                action("Debug: cache details", id: "log.debug") {
                    logger.debug("Cache hit", category: "cache", metadata: ["key": "avatar-42", "bytes": 18_204])
                }
            }
            Section("Privacy") {
                action("Sign in (sensitive and private values)", id: "log.signin") {
                    logger.notice("Signed in", category: "auth", metadata: [
                        "method": "password",
                        "email": .private("ada@example.com"),
                        "password": .sensitive("hunter2"),
                        "authorization": "Bearer abc.def.ghi",
                    ])
                }
                action("Request URL (query stripped)", id: "log.url") {
                    let url = URL(string: "https://api.example.com/v1/search?q=private+words&session=abc")!
                    logger.info("Search request", category: "network", metadata: ["url": .url(url)])
                }
            }
            Section("Context") {
                action("Correlated request", id: "log.correlated") {
                    Task {
                        await LogContext.withCorrelationID("REQ-\(Int.random(in: 1000...9999))") {
                            logger.info("Request started", category: "network")
                            try? await Task.sleep(nanoseconds: 50_000_000)
                            logger.info("Request finished", category: "network", metadata: ["status": 200])
                        }
                    }
                }
                action("Burst of 100 records", id: "log.burst") {
                    for index in 1...100 {
                        logger.debug("Burst record \(index)", category: "burst", metadata: ["index": .public(index)])
                    }
                }
            }
            Section {
                Text(lastAction)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("log.status")
                NavigationLink("Live console") { LiveLogConsole(buffer: services.live) }
                    .accessibilityIdentifier("log.live")
            }
        }
        .navigationTitle("AppLoggerKit")
    }

    private func action(_ title: String, id: String, perform: @escaping () -> Void) -> some View {
        Button(title) {
            perform()
            lastAction = "Logged: \(title)"
        }
        .accessibilityIdentifier(id)
    }
}
