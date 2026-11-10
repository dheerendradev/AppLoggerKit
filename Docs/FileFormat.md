# File format

## Files

A `FileLogStore` writes to `FileLogConfiguration.directory`:

- **iOS, iPadOS, Mac Catalyst:** `Library/Application Support/AppLoggerKit/Logs/`
- **macOS:** `~/Library/Application Support/<bundle identifier>/AppLoggerKit/Logs/`

File names are `<prefix>-<UTC start time>.jsonl`, for example `log-20261110T091502123Z.jsonl`. Names sort in creation order. If two files would start in the same millisecond, the second name moves forward by a millisecond.

Use one store per directory and prefix. Two stores (or two processes, such as an app and its extension) writing the same files would interleave lines. Give extensions their own prefix or directory.

## JSON Lines

Each line is one JSON object terminated by `\n`, encoded with sorted keys and UTF-8. Schema version 1:

```json
{
  "category": "profile",
  "context": {"correlationID": "REQ-42"},
  "error": {"code": -1001, "description": "The request timed out.", "domain": "NSURLErrorDomain", "type": "NSError"},
  "id": "8E3C1B0A-6B0E-4C4A-9C3F-2D8A7E9F0B11",
  "level": "error",
  "message": "Unable to load profile",
  "metadata": {"attempt": 2, "feature": "profile", "user": "<redacted>"},
  "privacy": {"user": "private"},
  "schema": 1,
  "sequence": 118,
  "source": {"file": "MyApp/ProfileRepository.swift", "function": "load()", "line": 42},
  "subsystem": "com.example.myapp",
  "timestamp": "2026-11-10T09:15:02.123Z"
}
```

(Shown pretty-printed; on disk each record is a single line.)

| Key | Type | Required | Notes |
|---|---|---|---|
| `schema` | integer | yes | 1 for this version |
| `id` | UUID string | yes | |
| `timestamp` | string | yes | ISO 8601, UTC, milliseconds |
| `level` | string | yes | `trace`, `debug`, `info`, `notice`, `warning`, `error`, `critical`. Readers also accept `verbose` and `fault` |
| `message` | string | yes | after redaction |
| `sequence` | integer | no | per-logger order; gaps mean dropped records |
| `subsystem`, `category` | string | no | |
| `source` | object | no | `file` is `#fileID` (module/file), never an absolute path |
| `metadata` | object | no | plain JSON values |
| `privacy` | object | no | class of each non-public metadata key |
| `context` | object of strings | no | from `LogContext` |
| `error` | object | no | `type`, `description`, `domain`, `code`, optional `underlying` array |

### Compatibility

- Writers add keys only in a new schema version.
- Readers ignore unknown keys and accept newer `schema` values, so older apps can read newer files best-effort.
- Lines that aren't valid JSON, or miss a required key, are skipped and counted as malformed (`LogPage.malformedLineCount`, `LogStatistics.malformedLineCount`).
- A final line without `\n` is treated as still being written and isn't returned. When a store reopens a file whose last line is incomplete (the app was killed mid-write), it ends that line first, so it becomes one malformed line rather than corrupting the next record.

Records can be inspected with standard tools:

```bash
jq -c 'select(.level == "error")' log-*.jsonl
```

## Rotation

A new file starts when the next record would push the active file past `rotation.maxFileSize` (default 5 MB), when the active file is older than `rotation.interval` (default 24 h), or when `store.rotate()` is called. With `openingBehavior: .appendToLatest` (the default) a new launch continues the newest file if it's within both limits.

## Retention

Applied when the store first opens a file, after every rotation, and on `enforceRetention()`:

1. delete closed files not modified within `retention.maxAge` (default 7 days);
2. delete the oldest closed files while there are more than `retention.maxFileCount` files (default 10, including the active one);
3. delete the oldest closed files while closed files plus room for the active file to reach `maxFileSize` exceed `retention.maxTotalBytes` (default 50 MB).

The active file is never deleted. `deleteFiles(olderThan:)` and `deleteAll()` are available for manual cleanup.

## Exports

`LogExporter.export(_:)` writes one file:

| Format | File | Contents |
|---|---|---|
| `.jsonLines` | `<name>.jsonl` | redacted records in the schema above |
| `.plainText` | `<name>.txt` | one `TextLogFormatter` line per record (UTC ISO timestamps, all fields) |
| `.zip` | `<name>.zip` | `logs.jsonl`, `logs.txt`, `manifest.json` |

ZIP entries use deflate (or are stored when deflate doesn't help), UTF-8 names and no ZIP64, so archives are limited to 4 GB. Use `maxBytes` (default 10 MB) to keep them small.

`manifest.json` (format version 1):

```json
{
  "app": {"build": "34", "bundleIdentifier": "com.example.myapp", "name": "My App", "version": "1.2"},
  "exportedAt": "2026-11-10T09:30:00.000Z",
  "files": [{"byteCount": 48211, "name": "logs.jsonl"}, {"byteCount": 30987, "name": "logs.txt"}],
  "firstRecordAt": "2026-11-09T09:30:01.250Z",
  "formatVersion": 1,
  "lastRecordAt": "2026-11-10T09:29:58.004Z",
  "malformedLinesSkipped": 0,
  "note": "Ticket 4821",
  "operatingSystem": "iOS",
  "operatingSystemVersion": "Version 18.2 (Build 22C150)",
  "recordCount": 412,
  "recordSchemaVersion": 1,
  "sourceFiles": ["log-20261109T080000000Z.jsonl", "log-20261110T080000000Z.jsonl"],
  "truncated": false
}
```

`truncated` is `true` when `maxBytes` left out older records; the export always keeps the newest records that fit.
