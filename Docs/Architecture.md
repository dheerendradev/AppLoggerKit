# Architecture

## Modules

```
AppLoggerCore        Foundation only
├── AppLoggerOSLog   + os
├── AppLoggerFile    + Compression (ZIP)
│   └── AppLoggerUI  + SwiftUI / UIKit (optional)
└── AppLoggerTesting
```

Remote analytics, crash reporting and backend integrations are out of scope. Write a `LogDestination` in your app if you need to forward records.

## The path of a log call

```
logger.info("…", metadata: …)              caller's thread
  1. level check (enabled? ≥ lowest destination level? ≥ category threshold?)
     └─ below: return. The message and metadata closures are never evaluated.
  2. build LogRecord: id, timestamp (ms), message, metadata (logger's + call's), LogContext, error
  3. Redactor (logger's)
  4. lock: assign sequence number, append to queue (or drop if full)
  5. immediate destinations (OSLogDestination) write now
                                            background task
  6. take every queued item at once
  7. for each record, for each queued destination with minimumLevel ≤ level: await write(record)
  8. for each flush marker: await flush() on every destination, then resume the waiter
```

Steps 1 to 5 are synchronous and never do I/O. Steps 6 to 8 run on one detached task at `.utility` priority.

## Ordering guarantees

- **Sequence:** every record that passes the level check gets the next `sequence` number for its logger, even if it's then dropped. Gaps in a destination's sequence numbers mean records were dropped.
- **Queued destinations** receive records in sequence order, one at a time. A destination's `write` is never called concurrently with itself.
- **Across threads:** two calls on different threads are ordered by whichever takes the queue lock first. Calls on one thread or in one task stay in program order.
- **Immediate destinations** are called on the logging thread right after the record is enqueued. Calls from different threads can reach them in a different order than their sequence numbers.
- **Files** are written in sequence order, because the file store is fed by the queue.

## Flush

`await logger.flush()` enqueues a marker. It returns after every record enqueued before it was written by every queued destination, and after each destination's `flush()` (for files: buffer written and `synchronize()`) returned. Flush markers are never dropped. After `shutdown()`, `flush()` returns immediately.

When to flush:

- before reading or exporting files (`LogReader(store:)` and `LogExporter` flush the store, but records still in the logger's queue need `logger.flush()`);
- when the app moves to the background;
- before a deliberate `fatalError`, if you want the record on disk (OSLog already has it).

## Backpressure

The queue holds `queueCapacity` records (10,000 by default). When it's full, new records are dropped and counted in `diagnostics().recordsDropped`; the caller never waits. Immediate destinations still receive dropped records. Raise the capacity for bursty workloads, lower the level, or set a file `bufferSize` to speed up writing.

## Concurrency model

| Type | Isolation |
|---|---|
| `AppLogger` | `Sendable` struct; copies share one `LoggerCore` |
| `LoggerCore` / queue | `NSLock`-protected state; one consumer task |
| `FileLogStore` | `actor`; all file I/O, rotation and retention are serialized |
| `LogReader`, `LogExporter` | `Sendable` structs; reading runs on the caller's task, off the main actor when called from it with `await` |
| `LiveLogBuffer` | `@MainActor` `ObservableObject` |
| `LogContext.current` | `@TaskLocal` |

The package builds in the Swift 6 language mode with complete concurrency checking.

`LogContext` follows task-local inheritance: structured child tasks and `Task { }` inherit context; `Task.detached`, `DispatchQueue` blocks and threads don't.

## Failure isolation

A destination that throws is reported (`diagnostics().destinationFailures`, `onDestinationError`) and skipped for that record. Other destinations and the call site are unaffected. A destination that traps (force unwrap, `fatalError`) still crashes the app: Swift can't catch traps.

File-specific failures:

| Situation | Behaviour |
|---|---|
| Directory can't be created | `FileLogError.directoryUnavailable`; retried on the next record |
| Free space below `minimumFreeSpace` | `FileLogError.insufficientStorage`; space rechecked every 256 writes and on rotation |
| Write fails (disk full, protected file while locked) | `FileLogError.writeFailed`; buffer discarded, file closed, new file on next record |
| Active file deleted from outside | detected within 256 writes; a new file is opened |
| App stopped mid-line | next launch ends that line; readers skip it as malformed |

## Benchmarks

`swift run -c release --package-path Benchmarks [count]` logs a burst of records (default 100,000) with two metadata values per scenario and prints the cost per call on the calling thread, and the cost per record until `flush()` returns.

Results on an Intel Core i7-8850H MacBook Pro (macOS 15) with a load average around 10 from other apps, so treat them as upper bounds. Apple silicon devices are several times faster.

| Scenario | Call (ns/record) | Until flushed (ns/record) |
|---|---:|---:|
| Disabled (below minimum level) | ~130 | ~130 |
| Queued no-op destination | ~9,300 | ~9,300 |
| OSLog only | ~13,700 | ~13,700 |
| File only (64 KB buffer) | ~6,900 | ~74,000 |
| OSLog + file + no-op | ~14,500 | ~72,000 |

Where the time goes in an enabled call: building the record (UUID, timestamp, metadata dictionary) and running the default redactor dominate. File throughput is bound by `JSONEncoder`, which runs on the background task, not the caller's.

Tips:

- Guard expensive preparation with `logger.isEnabled(.debug)`.
- Use `Redactor.minimal` in hot debug-only paths if you control the inputs.
- Set `FileLogConfiguration.bufferSize` (for example 64 KB) when logging heavily to files, and flush on backgrounding.
