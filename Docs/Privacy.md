# Privacy

Logs travel further than most app data: into sysdiagnoses, support emails, bug trackers and screenshots. AppLoggerKit's defaults assume that, and redaction is applied before data reaches any output.

## What is never captured

AppLoggerKit records only what your code passes to a log call. It doesn't capture:

- request or response bodies, or HTTP headers;
- device identifiers (IDFA, IDFV, serial numbers, hardware model strings);
- user names, locations or any other personal data;
- anything from other apps or the system.

Export manifests contain the app's name, version, build and bundle identifier, the OS name and version, and the export time. Nothing identifies the device or the user.

## Privacy classes

Every metadata value has a class:

| Class | How to write it | Console | OSLog | Files | Exports |
|---|---|---|---|---|---|
| `public` | literals, `.public(x)`, `.url(u)` | shown | shown (`.public`) | stored | stored |
| `private` | `.private(x)` | shown¹ | hidden as `<private>` (`.private`) | `<redacted>` | `<redacted>` |
| `sensitive` | `.sensitive(x)` | `<redacted>` | `<redacted>` | `<redacted>` | `<redacted>` |

¹ Unless the logger uses `Redactor.strict` (the `.production` preset) or `ConsoleDestination(redactPrivateValues: true)`.

Literals are public because you wrote them. A value computed at runtime has to be wrapped, so this doesn't compile:

```swift
logger.info("Signed in", metadata: ["email": "\(user.email)"])   // error: interpolation isn't a literal
```

Use `.private(user.email)` or leave it out.

**The message is not classified.** It's treated as public text after pattern redaction. Put dynamic values in metadata, not in the message.

## Redaction pipeline

`Redactor` runs on each record, in this order:

1. `sensitive` values are replaced with `<redacted>`.
2. Values whose **key** contains a sensitive fragment are replaced, whatever their class. Defaults: `authorization`, `token`, `password`, `passwd`, `secret`, `cookie`, `apikey`, `api_key`, `api-key`, `credential`, `privatekey`, `private_key`, `signature`. Matching ignores ASCII case and applies inside nested dictionaries and to context keys. It errs on the side of redacting (`tokenCount` is redacted too).
3. `private` values are replaced when `privateValues == .redact`.
4. Custom transforms run, for example to hash or truncate a value.
5. Pattern rules run on the message, string values, context values and error descriptions. Defaults: `Bearer …`/`Basic …` credentials, JSON Web Tokens and `password=…` / `token: …` / `api_key=…` assignments. `RedactionRule.emailAddresses` is available but not on by default.

Where it runs:

| Stage | Redactor | Private values |
|---|---|---|
| Logger (before any destination) | `LoggerConfiguration.redactor`, default `.default` | kept (`.production` preset: redacted) |
| File destination (before writing) | `FileLogConfiguration.redactor`, default `.strict` | redacted |
| Export (before writing the export) | `LogExportRequest.redactor`, default `.strict` | redacted |

So records you stored with a permissive file redactor are still cleaned when exported.

### Custom rules

```swift
let redactor = Redactor.default.adding([
    .keys(["iban", "ssn"]),
    .key(matching: { $0.hasPrefix("pii_") }),
    .transform(key: "email") { value in
        guard let email = value.stringValue, let at = email.firstIndex(of: "@") else { return value }
        return .string("***" + email[at...])
    },
    try .pattern(#"\b\d{4}-\d{4}-\d{4}-\d{4}\b"#, template: "<card>", hints: ["-"]),
    .emailAddresses,
])
```

`hints` let a pattern skip text that can't match, which keeps redaction cheap for ordinary messages.

### URLs

`.url(_:)` metadata and `SafeURL.string(for:)` always remove user and password, and by default remove the fragment and replace query values:

| Redaction | `https://u:p@api.test/users/123456?id=42&sort=asc#top` |
|---|---|
| `.default` | `https://api.test/users/123456?id=REDACTED&sort=REDACTED` |
| `URLRedaction(query: .allow(["sort"]))` | `https://api.test/users/123456?id=REDACTED&sort=asc` |
| `URLRedaction(query: .remove)` | `https://api.test/users/123456` |
| `.strict` | `https://api.test/users/:id` |

Sensitive parameter names (`token`, `access_token`, …) are redacted even with `.keep` or `.allow`.

## OSLog annotations vs file redaction

These are two separate mechanisms:

- **AppLoggerKit redaction** changes the record itself. A redacted value is gone; nothing downstream can recover it.
- **OSLog privacy annotations** (`privacy: .private`) tell the unified logging system to store a value but show it as `<private>` unless a debugger is attached or a logging configuration profile enables private data. The value still exists in the system log.

`OSLogDestination` receives the record after the logger's redaction, then:

- annotates the message with `messagePrivacy` (default `.public`, because it has been pattern-redacted; use `.private` if your messages may contain user input);
- annotates public metadata, context and errors as `.public`;
- annotates private metadata as `.private`.

Sensitive values never reach OSLog at all.

## Storage

- **File logging is opt-in.** No files exist unless the app adds a `FileLogDestination`.
- **Not encrypted by AppLoggerKit.** Log files are ordinary files. On iOS, iPadOS and Mac Catalyst they use the system's Data Protection (`FileLogConfiguration.protection`, default `.completeUntilFirstUserAuthentication`, which keeps background logging working). On macOS, protection depends on FileVault.
- **Excluded from backups** by default (`excludeFromBackup`).
- **Bounded.** Retention limits file count, total size and age.
- **Not tamper-proof.** Anyone with access to the app's container can edit the files. Don't use them as an audit trail.

## Exports

An export is a new file in `tmp/AppLoggerKitExports` (or a directory you choose) that your app hands to `ShareLink` or `UIActivityViewController`. Before writing it, the exporter applies the request's query, size limit and redactor. The `note` field is for a support reference such as a ticket number. It's pattern-redacted, but don't put personal data in it. Call `LogExporter.removeExports()` after sharing.

## Checklist for app teams

- [ ] Messages contain no user input; dynamic values are metadata with the right class.
- [ ] Tokens, passwords and keys are `.sensitive`, or their keys match a sensitive fragment.
- [ ] URLs are logged with `.url(_:)`.
- [ ] Release builds use `.preset(.production, …)` or `redactor: .strict`.
- [ ] The privacy policy mentions diagnostic logs if users can export and send them.
