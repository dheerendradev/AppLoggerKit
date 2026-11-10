import Foundation
import Testing
@testable import AppLoggerCore

@Suite("Records")
struct RecordTests {
    static let sample = LogRecord(
        timestamp: Date(timeIntervalSince1970: 1_793_000_000.123_456),
        sequence: 7,
        level: .warning,
        message: "Disk almost full",
        subsystem: "com.example.app",
        category: "storage",
        source: SourceLocation(file: "App/Storage.swift", function: "check()", line: 42),
        metadata: ["free": 1024, "volume": "data", "user": .private("u-1"), "nested": MetadataValue(["a": [1, 2.5, true, nil]])],
        context: ["correlationID": "c-1"],
        error: LogErrorInfo(type: "IOError", description: "No space", domain: "NSPOSIXErrorDomain", code: 28))

    @Test func roundTripsThroughJSON() throws {
        let data = try JSONEncoder().encode(Self.sample)
        let decoded = try JSONDecoder().decode(LogRecord.self, from: data)
        #expect(decoded == Self.sample)
        #expect(decoded.metadata["user"]?.privacy == .private)
        #expect(decoded.correlationID == "c-1")
    }

    @Test func jsonIsPlainAndVersioned() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = try #require(String(data: encoder.encode(Self.sample), encoding: .utf8))
        #expect(json.contains(#""schema":1"#))
        #expect(json.contains(#""timestamp":"2026-10-26T"#))
        #expect(json.contains(#".123Z""#))
        #expect(json.contains(#""level":"warning""#))
        #expect(json.contains(#""free":1024"#))
        #expect(json.contains(#""privacy":{"user":"private"}"#))
    }

    @Test func timestampsKeepMillisecondPrecision() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000.987_654)
        let record = LogRecord(timestamp: date, level: .info, message: "", subsystem: "", category: "")
        #expect(abs(record.timestamp.timeIntervalSince(date)) < 0.001)
        #expect(Timestamp.iso8601(record.timestamp) == "2023-11-14T22:13:20.987Z")
        #expect(Timestamp.parseISO8601("2023-11-14T22:13:20.987Z") == record.timestamp)
        #expect(Timestamp.parseISO8601("2023-11-14T22:13:20Z") == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(Timestamp.parseCompact(Timestamp.compact(record.timestamp)[...]) == record.timestamp)
        #expect(Timestamp.parseISO8601("yesterday") == nil)
    }

    @Test(arguments: [
        #"{"schema":1}"#,
        #"{"schema":1,"id":"not-a-uuid","timestamp":"2026-01-01T00:00:00.000Z","level":"info","message":"x"}"#,
        #"{"schema":1,"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","timestamp":"soon","level":"info","message":"x"}"#,
        #"{"schema":1,"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","timestamp":"2026-01-01T00:00:00.000Z","level":"loud","message":"x"}"#,
        "not json",
    ])
    func malformedRecordsFailToDecode(json: String) {
        #expect(throws: (any Error).self) { try JSONDecoder().decode(LogRecord.self, from: Data(json.utf8)) }
    }

    @Test func newerSchemasAndMissingOptionalFieldsDecode() throws {
        let json = #"""
            {"schema":2,"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","timestamp":"2026-01-01T00:00:00.000Z",
             "level":"fault","message":"x","futureField":{"a":1}}
            """#
        let record = try JSONDecoder().decode(LogRecord.self, from: Data(json.utf8))
        #expect(record.schema == 2)
        #expect(record.level == .critical)
        #expect(record.metadata.isEmpty)
        #expect(record.category == "")
    }

    @Test func metadataLiteralsArePublicAndHelpersClassify() {
        let metadata: LogMetadata = [
            "s": "text", "i": 1, "d": 1.5, "b": true,
            "p": .private("me@example.com"), "x": .sensitive("hunter2"), "o": .public(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00CF4FC964FF")!),
        ]
        #expect(metadata["s"]?.privacy == .public)
        #expect(metadata["i"]?.value == .int(1))
        #expect(metadata["p"]?.privacy == .private)
        #expect(metadata["x"]?.privacy == .sensitive)
        #expect(metadata["o"]?.value == "6F9619FF-8B86-D011-B42D-00CF4FC964FF")
        #expect(LogPrivacy.public < .private && LogPrivacy.private < .sensitive)
    }

    @Test func logValueDecodesEachJSONType() throws {
        let json = #"{"s":"a","i":3,"d":2.5,"b":false,"n":null,"a":[1,"x"],"o":{"k":true}}"#
        let value = try JSONDecoder().decode(LogValue.self, from: Data(json.utf8))
        #expect(value == ["s": "a", "i": 3, "d": 2.5, "b": false, "n": nil, "a": [1, "x"], "o": ["k": true]])
        #expect(LogValue.array([1, "x"]).displayString == #"[1, "x"]"#)
    }

    @Test func errorInfoCapturesDomainCodeAndUnderlyingErrors() {
        let underlying = NSError(domain: "Inner", code: 2)
        let error = NSError(domain: "Outer", code: 1, userInfo: [
            NSUnderlyingErrorKey: underlying, NSLocalizedDescriptionKey: "Outer failed",
        ])
        let info = LogErrorInfo(error)
        #expect(info.domain == "Outer")
        #expect(info.code == 1)
        #expect(info.description == "Outer failed")
        #expect(info.underlying.first?.domain == "Inner")

        struct Stable: LoggableError {
            var logDescription: String { "profile.decodeFailed" }
        }
        #expect(LogErrorInfo(Stable()).description == "profile.decodeFailed")
    }
}
