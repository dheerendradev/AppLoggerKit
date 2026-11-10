import AppLoggerTesting
import Foundation
import Testing
@testable import AppLoggerCore

@Suite("Privacy and redaction")
struct RedactionTests {
    @Test func sensitiveValuesNeverReachDestinations() async throws {
        let (logger, capture) = AppLogger.capturing(redactor: .minimal)
        logger.info("Signed in", metadata: ["token": .sensitive("abc123"), "method": "password"])
        await logger.flush()
        let record = try #require(capture.records.first)
        #expect(record.metadata["token"]?.value == "<redacted>")
        #expect(record.metadata["method"]?.value == "password")
    }

    @Test(arguments: ["Authorization", "accessToken", "refresh_token", "password", "client-secret", "Set-Cookie", "x-api-key"])
    func sensitiveKeysAreRedactedWhateverTheClass(key: String) {
        let redacted = Redactor.default.redact(key: key, value: "value")
        #expect(redacted.value == "<redacted>")
        #expect(redacted.privacy == .sensitive)
    }

    @Test func privateValuesAreKeptByDefaultAndRedactedWhenStrict() {
        let value = MetadataValue.private("Ada Lovelace")
        #expect(Redactor.default.redact(key: "name", value: value).value == "Ada Lovelace")
        #expect(Redactor.strict.redact(key: "name", value: value).value == "<redacted>")
        #expect(Redactor.strict.redact(key: "name", value: value).privacy == .private)
    }

    @Test func nestedDictionariesAreRedactedByKey() {
        let value = MetadataValue(["user": ["id": 1, "password": "pw"], "headers": ["Authorization": "Bearer x"]])
        let redacted = Redactor.default.redact(key: "request", value: value)
        #expect(redacted.value == ["user": ["id": 1, "password": "<redacted>"], "headers": ["Authorization": "<redacted>"]])
    }

    @Test(arguments: [
        ("Header: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc", "Header: Bearer <redacted>"),
        ("jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.sig-part", "jwt <redacted-jwt>"),
        ("login password=hunter2&user=ada", "login password=<redacted>&user=ada"),
        (#"{"refresh_token": "r-123", "ok": true}"#, #"{"refresh_token": "<redacted>", "ok": true}"#),
        ("api_key: k-999 sent", "api_key: <redacted> sent"),
        ("Basic dXNlcjpwYXNz", "Basic <redacted>"),
        ("3 tokens left", "3 tokens left"),
        ("nothing to see", "nothing to see"),
    ])
    func defaultPatternsRedactFreeText(input: String, expected: String) {
        #expect(Redactor.default.redact(text: input) == expected)
    }

    @Test func recordRedactionCoversMessageContextAndErrors() {
        let record = LogRecord(
            level: .error, message: "Retrying with password=abc", subsystem: "s", category: "c",
            metadata: ["url": "https://x.test/?token=abc"],
            context: ["sessionToken": "s-1", "requestID": "r-1"],
            error: LogErrorInfo(type: "E", description: "Bad Bearer abc.def", domain: "d", code: 1))
        let redacted = Redactor.default.redact(record)
        #expect(redacted.message == "Retrying with password=<redacted>")
        #expect(redacted.metadata["url"]?.value == "https://x.test/?token=<redacted>")
        #expect(redacted.context == ["sessionToken": "<redacted>", "requestID": "r-1"])
        #expect(redacted.error?.description == "Bad Bearer <redacted>")
    }

    @Test func customRulesAndTransforms() throws {
        let redactor = Redactor.default.adding([
            .keys(["iban"]),
            .key(matching: { $0.hasPrefix("pii_") }),
            .transform(key: "email") { value in
                guard let email = value.stringValue, let at = email.firstIndex(of: "@") else { return value }
                return .string("***" + email[at...])
            },
            try .pattern(#"\b\d{4}-\d{4}-\d{4}-\d{4}\b"#, template: "<card>", hints: ["-"]),
            .emailAddresses,
        ])
        #expect(redactor.redact(key: "customerIBAN", value: "DE00").value == "<redacted>")
        #expect(redactor.redact(key: "pii_phone", value: "123").value == "<redacted>")
        #expect(redactor.redact(key: "email", value: "ada@example.com").value == "***@example.com")
        #expect(redactor.redact(text: "card 1234-5678-9012-3456 from bob@example.org")
            == "card <card> from <redacted-email>")
        #expect(throws: (any Error).self) { try RedactionRule.pattern("(unclosed") }
    }

    @Test func productionPresetRedactsPrivateValuesEverywhere() async throws {
        let capture = InMemoryLogDestination()
        let logger = AppLogger(configuration: .preset(.production, subsystem: "s", destinations: [capture]))
        logger.info("Opened", metadata: ["user": .private("ada"), "screen": "home"])
        await logger.flush()
        let record = try #require(capture.records.first)
        #expect(record.metadata["user"]?.value == "<redacted>")
        #expect(record.metadata["screen"]?.value == "home")
    }

    @Test(arguments: [
        ("https://user:pw@api.test/v1/items?id=42&sort=asc#frag", URLRedaction.default,
         "https://api.test/v1/items?id=REDACTED&sort=REDACTED"),
        ("https://api.test/v1/items?id=42", URLRedaction(query: .remove), "https://api.test/v1/items"),
        ("https://api.test/v1/items?id=42&sort=asc&token=t", URLRedaction(query: .allow(["sort", "token"])),
         "https://api.test/v1/items?id=REDACTED&sort=asc&token=REDACTED"),
        ("https://api.test/v1/items?sort=asc&access_token=t", URLRedaction(query: .keep),
         "https://api.test/v1/items?sort=asc&access_token=REDACTED"),
        ("https://api.test/users/123456/orders/6F9619FF-8B86-D011-B42D-00CF4FC964FF/v2?x=1", URLRedaction.strict,
         "https://api.test/users/:id/orders/:id/v2"),
    ])
    func safeURLs(input: String, redaction: URLRedaction, expected: String) {
        #expect(SafeURL.string(for: URL(string: input)!, redaction) == expected)
    }

    @Test func urlMetadataIsSanitizedAndPublic() {
        let value = MetadataValue.url(URL(string: "https://a.test/p?q=secret")!)
        #expect(value.value == "https://a.test/p?q=REDACTED")
        #expect(value.privacy == .public)
    }
}
