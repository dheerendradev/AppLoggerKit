# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-11-10

### Added

**AppLoggerCore**
- `AppLogger`:
  - levels `trace`, `debug`, `info`, `notice`, `warning`, `error` and `critical`;
  - lazy messages and metadata (autoclosures), so disabled calls cost a lock and a comparison;
  - minimum levels globally, per category (`LevelPolicy`) and per destination, changeable at runtime;
  - scoped loggers with a default category and shared metadata;
  - `flush()`, `shutdown()` and `diagnostics()` (dispatched, dropped and per-destination failure counts).
- `LogRecord`: versioned (schema 1) Codable record with timestamp, level, message, subsystem, category, source location, sequence number, metadata, context and error.
- Metadata privacy classes `public`, `private` and `sensitive`. Literals are public; runtime values must be wrapped.
- `Redactor` with sensitive-key fragments, private-value handling, custom key rules, transforms and regex patterns (bearer tokens, JWTs and credential assignments by default, email addresses optional).
- `SafeURL` and `.url(_:)` metadata that strip credentials, fragments and query values.
- `LogContext` task-local context with correlation, request and session ID helpers.
- `LogQuery` for filtering by level, date range, category, subsystem, text, metadata and context.
- `TextLogFormatter` and `ConsoleDestination`.
- `LogDestination` and `ImmediateLogDestination` protocols, with failure isolation.
- `LoggerConfiguration` presets for development, staging and production, and `AppLogger.disabled`.

**AppLoggerOSLog**
- `OSLogDestination` using `os.Logger`, with documented level mapping and OSLog privacy annotations for the message and for public and private metadata.

**AppLoggerFile**
- `FileLogStore` actor and `FileLogDestination`: JSON Lines files, rotation by size and interval, retention by file count, total bytes and age (the active file is never deleted), optional buffering, Data Protection, backup exclusion, low-storage and partial-write handling.
- `LogReader`: streaming reads, cursor paging, tail and statistics; skips and counts malformed lines.
- `LogExporter`: JSON Lines, plain-text and ZIP exports with a manifest, query filters, size limits that keep the newest records, and redaction before export.

**AppLoggerUI**
- `LogViewer`, `LogRecordRow`, `LogRecordDetailView`, `LogExportButton`, `LiveLogBuffer`, `LiveLogConsole`, `LogViewerViewController`, `UIActivityViewController(logExport:)`, and the `\.appLogger` environment value.

**AppLoggerTesting**
- `InMemoryLogDestination`, `FailingLogDestination` and `AppLogger.capturing()`.

**Project**
- Sample app `Examples/LoggerDemo` with UI tests, benchmarks package, documentation and CI.

[1.0.0]: https://github.com/eeshuu/AppLoggerKit/releases/tag/1.0.0
