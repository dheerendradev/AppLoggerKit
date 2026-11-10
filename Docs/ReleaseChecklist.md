# Release checklist

Versions follow [Semantic Versioning](https://semver.org/). SPM resolves releases from git tags (`1.0.0`, without a `v` prefix).

| Change | Version |
|---|---|
| Removing or renaming public API, changing a default that affects what is logged or redacted, a record schema change that old readers can't read | Major |
| New destinations, options, redaction rules, query criteria; a new record schema version that old readers can still read | Minor |
| Fixes, performance, documentation | Patch |

Loosening a privacy default (for example keeping private values in files) is always a major change and needs a changelog note.

## Before tagging

- [ ] `swift build -c release` and `swift test` pass on macOS with no warnings.
- [ ] `xcodebuild test -scheme AppLoggerKit-Package` passes on an iOS simulator.
- [ ] The sample app builds, and its UI tests pass:

  ```bash
  xcodebuild test -project Examples/LoggerDemo/LoggerDemo.xcodeproj -scheme LoggerDemo \
    -destination 'platform=iOS Simulator,name=iPhone 16'
  ```

- [ ] Benchmarks run (`swift run -c release --package-path Benchmarks`) and show no large regression; update the table in `Docs/Architecture.md` if numbers moved.
- [ ] Redaction tests cover any new default key or pattern.
- [ ] If `LogRecord` changed: `LogRecord.schemaVersion` bumped, `Docs/FileFormat.md` updated, and a test decodes the previous version's JSON.
- [ ] New public API has doc comments and appears in the README or `Docs/`.
- [ ] `CHANGELOG.md` has a section for the version, with migration notes for breaking changes.

## Tagging

```bash
git tag 1.1.0
git push origin 1.1.0
```

Then create a GitHub release with the changelog section as its notes.
