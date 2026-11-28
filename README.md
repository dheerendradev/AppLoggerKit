# AppLoggerKit

A privacy-conscious logging and local diagnostics framework for Swift, SwiftUI and UIKit apps, distributed with Swift Package Manager. It combines Apple's unified logging (OSLog) with optional structured file logs, filtering, retention, redaction and safe export.

No third-party dependencies.

| Module | What it gives you |
|---|---|
| `AppLoggerCore` | `AppLogger` (seven levels, lazy messages, categories, scoped loggers), structured `LogRecord` with a versioned JSON schema, classified metadata (`public` / `private` / `sensitive`), `Redactor` with key and pattern rules, `SafeURL`, `LogContext` for correlation IDs, `LogQuery`, `TextLogFormatter`, `ConsoleDestination` and the `LogDestination` protocol. Foundation only. |
| `AppLoggerOSLog` | `OSLogDestination`: `os.Logger` output with level mapping, subsystem/category filtering in Console.app and OSLog privacy annotations. |
| `AppLoggerFile` | `FileLogDestination` and `FileLogStore`: JSON Lines files, size and time rotation, retention by count, bytes and age, file protection, low-storage handling. `LogReader` for streaming search, paging and statistics. `LogExporter` for redacted JSON Lines, text or ZIP exports with a manifest. |
| `AppLoggerUI` | Optional: `LogViewer`, `LogExportButton` (ShareLink), `LiveLogConsole`, `LogViewerViewController`, `UIActivityViewController(logExport:)`, and `\.appLogger` in the SwiftUI environment. |
| `AppLoggerTesting` | `InMemoryLogDestination`, `FailingLogDestination` and `AppLogger.capturing()` for your app's tests. |

**Requirements:** iOS 16+, iPadOS 16+, Mac Catalyst 16+, macOS 13+. Xcode 16 or later, Swift 6 toolchain.

## Installation

In Xcode, choose **File ▸ Add Package Dependencies…**, enter the repository URL, and add the products you need. Or in `Package.swift`:

```swift
.package(url: "https://github.com/dheerendradev/AppLoggerKit.git", from: "1.0.0"),
// …
.target(name: "App", dependencies: [
    .product(name: "AppLoggerCore", package: "AppLoggerKit"),
    .product(name: "AppLoggerOSLog", package: "AppLoggerKit"),
    .product(name: "AppLoggerFile", package: "AppLoggerKit"),   // only if you want log files
    .product(name: "AppLoggerUI", package: "AppLoggerKit"),     // only for the viewer and share helpers
]),
.testTarget(name: "AppTests", dependencies: [
    .product(name: "AppLoggerTesting", package: "AppLoggerKit"),
]),
```

## Quick start

Configure the logger once at launch:

```swift
import AppLoggerCore
import AppLoggerFile
import AppLoggerOSLog

let fileLog = FileLogDestination(configuration: .default)   // opt-in: no files without it

let logger = AppLogger(configuration: .init(
    subsystem: "com.example.myapp",
    minimumLevel: .debug,
    categoryLevels: ["network": .trace],
    destinations: [OSLogDestination(), fileLog]
))

logger.info("Application launched", category: "lifecycle")
logger.error("Unable to load profile", metadata: [
    "feature": "profile", "attempt": 2,
], error: error)
```

Levels, from most verbose: `trace`, `debug`, `info`, `notice`, `warning`, `error`, `critical`. Messages and metadata are autoclosures, so a call below the active level costs a lock and a comparison and never builds its string.

Use the same logger in SwiftUI views, UIKit controllers, services and repositories. Pass it in (it's a `Sendable` value) or derive a scoped one:

```swift
final class ProfileRepository {
    private let log: AppLogger
    init(logger: AppLogger) { log = logger.scoped(category: "profile") }
}
```

In SwiftUI, `AppLoggerUI` puts it in the environment:

```swift
ContentView().appLogger(logger)

struct ContentView: View {
    @Environment(\.appLogger) private var logger
    var body: some View { Button("Save") { logger.info("Save tapped") } }
}
```

## Privacy

Logs end up in sysdiagnoses, support emails and bug trackers, so AppLoggerKit treats privacy as a feature:

- **Nothing is captured automatically:** no request or response bodies, headers, device identifiers or user data. Only what you pass is logged.
- **Metadata has a privacy class.** Literals are `public`. Runtime values must say what they are, so `"\(user.email)"` doesn't compile as metadata:

  ```swift
  logger.notice("Signed in", metadata: [
      "method": "password",              // public literal
      "userID": .private(user.id),       // shown in live outputs, redacted from files and exports
      "token": .sensitive(token),        // never reaches any destination
      "endpoint": .url(request.url!),    // credentials, fragment and query values stripped
  ])
  ```

- **Redaction runs before every destination.** Keys containing `authorization`, `token`, `password`, `secret`, `cookie`, `api_key` and similar are redacted whatever their class. Bearer tokens, JWTs and `password=…` patterns are removed from messages, string values, context and error descriptions. Add your own keys, patterns and transforms.
- **Files and exports are stricter.** They redact `private` values by default, and an export re-applies redaction to whatever was stored.
- **File logging is opt-in.** Files are not encrypted by AppLoggerKit. On iOS they use the system's file protection (`completeUntilFirstUserAuthentication` by default) and are excluded from backups.

[Docs/Privacy.md](Docs/Privacy.md) explains how OSLog privacy annotations relate to file redaction.

## Context and correlation IDs

```swift
try await LogContext.withCorrelationID(requestID) {
    logger.info("Fetching profile")          // context: correlationID=…
    try await api.loadProfile()              // every log inside, at any depth, carries it
}
```

Context follows Swift task-local rules: child tasks and `Task { }` inherit it; `Task.detached`, GCD and completion handlers don't. Identifiers always come from your app.

## Files, search and export

```swift
let store = fileLog.store
let reader = LogReader(store: store)

let recentErrors = try await reader.tail(matching: LogQuery(minimumLevel: .error, since: .now - 3600))
let page = try await reader.page(matching: .correlationID("REQ-42"), limit: 100)
let stats = try await reader.statistics()               // counts by level and category
for try await record in reader.records(matching: LogQuery(text: "timeout")) { … }

let usage = try await store.storageUsage()
try await store.deleteAll()

await logger.flush()                                    // write everything queued first
let export = try await LogExporter(store: store).export(LogExportRequest(
    format: .zip,                                       // logs.jsonl + logs.txt + manifest.json
    query: LogQuery(since: .now - 86_400),
    maxBytes: 5_000_000,                                // keeps the newest records that fit
    note: "Ticket 4821"
))
// Present export.url with ShareLink or UIActivityViewController(logExport: export).
```

Rotation (5 MB or 24 h) and retention (10 files, 50 MB, 7 days) are configurable in `FileLogConfiguration`. The active file is never deleted. See [Docs/FileFormat.md](Docs/FileFormat.md).

## Configuration per environment

```swift
#if DEBUG
let config = LoggerConfiguration.preset(.development, subsystem: id, destinations: [ConsoleDestination(), OSLogDestination()])
#else
let config = LoggerConfiguration.preset(.production, subsystem: id, destinations: [OSLogDestination(), fileLog])
#endif
let logger = AppLogger(configuration: config)

// Change levels at runtime (debug menu, remote flag) without touching call sites:
logger.updateLevels { $0.minimum = .debug; $0.categories["network"] = .trace }

// Turn logging off entirely:
let silent = AppLogger.disabled
```

| Preset | Minimum level | Private values in live outputs |
|---|---|---|
| `.development` | `trace` | shown |
| `.staging` | `debug` | shown |
| `.production` | `info` | redacted |

## Custom destinations

```swift
struct BreadcrumbDestination: LogDestination {
    let id = "breadcrumbs"
    let minimumLevel = LogLevel.notice
    func write(_ record: LogRecord) async throws { await Breadcrumbs.shared.add(record.message) }
}
```

A destination that throws doesn't affect the call site or other destinations. Failures are counted in `logger.diagnostics()` and passed to `onDestinationError`.

## Testing your app's logging

```swift
import AppLoggerTesting

@Test func loadingLogsProgress() async {
    let (logger, capture) = AppLogger.capturing()
    await ProfileRepository(logger: logger).load()
    await logger.flush()
    #expect(capture.messages == ["Loading profile", "Profile loaded"])
}
```

## Threading and performance

Every API can be called from any thread or actor. Log calls never block on I/O: records are numbered and queued under a lock, and one background task delivers them to destinations in order. `OSLogDestination` is the exception: it runs on the calling thread so the last records before a crash are not lost. `flush()` waits until everything logged before it has been written. [Docs/Architecture.md](Docs/Architecture.md) has the details and benchmark results.

## Sample app

`Examples/LoggerDemo` shows levels, privacy, context, the viewer, runtime levels, storage cleanup and export. Open `Examples/LoggerDemo/LoggerDemo.xcodeproj` and run it on a simulator.

## Documentation

- [Docs/Architecture.md](Docs/Architecture.md): modules, queueing, ordering, flush, concurrency and benchmarks
- [Docs/Privacy.md](Docs/Privacy.md): privacy classes, redaction, OSLog annotations and safe defaults
- [Docs/FileFormat.md](Docs/FileFormat.md): JSON Lines schema, file naming, rotation, retention and export format
- [Docs/ReleaseChecklist.md](Docs/ReleaseChecklist.md)

## Not included

Hosted dashboards and remote log ingestion, automatic analytics or behaviour tracking, crash reporting and symbolication, tamper-proof audit trails and encrypted storage. AppLoggerKit's files are ordinary local files.

## License

MIT. See [LICENSE](LICENSE).
