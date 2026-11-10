import Foundation

/// Fast, allocation-light timestamp formatting with millisecond precision.
///
/// Formatters from Foundation are either not `Sendable` or slow enough to show up in logging
/// benchmarks, so this uses the C time functions directly.
package enum Timestamp {
    /// `2026-11-10T09:15:02.123Z`
    package static func iso8601(_ date: Date) -> String {
        let (tm, millis) = components(date, offset: 0)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
            tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_sec, millis)
    }

    /// `09:15:02.123` in `timeZone`.
    package static func time(_ date: Date, timeZone: TimeZone) -> String {
        let (tm, millis) = components(date, offset: timeZone.secondsFromGMT(for: date))
        return String(format: "%02d:%02d:%02d.%03d", tm.tm_hour, tm.tm_min, tm.tm_sec, millis)
    }

    /// `20261110T091502123Z`, sortable and safe in file names.
    package static func compact(_ date: Date) -> String {
        let (tm, millis) = components(date, offset: 0)
        return String(
            format: "%04d%02d%02dT%02d%02d%02d%03dZ",
            tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_sec, millis)
    }

    /// Parses the output of `iso8601(_:)`, falling back to Foundation for other ISO 8601 forms.
    package static func parseISO8601(_ string: String) -> Date? {
        let digits = Array(string.utf8)
        if digits.count == 24, digits[4] == 0x2D, digits[10] == 0x54, digits[19] == 0x2E, digits[23] == 0x5A,
            let date = date(digits, year: 0, month: 5, day: 8, hour: 11, minute: 14, second: 17, millis: 20)
        {
            return date
        }
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(string) { return date }
        return try? Date.ISO8601FormatStyle().parse(string)
    }

    /// Parses the output of `compact(_:)`.
    package static func parseCompact(_ string: Substring) -> Date? {
        let digits = Array(string.utf8)
        guard digits.count == 19, digits[8] == 0x54, digits[18] == 0x5A else { return nil }
        return date(digits, year: 0, month: 4, day: 6, hour: 9, minute: 11, second: 13, millis: 15)
    }

    /// Rounds down to whole milliseconds, the precision records are stored with.
    package static func truncated(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded(.down) / 1000)
    }

    private static func components(_ date: Date, offset: Int) -> (tm, Int32) {
        // Records hold whole milliseconds (see `truncated`), so rounding recovers them exactly.
        let totalMillis = Int64((date.timeIntervalSince1970 * 1000).rounded())
        let (wholeSeconds, remainder) = totalMillis.quotientAndRemainder(dividingBy: 1000)
        var seconds = time_t(remainder < 0 ? wholeSeconds - 1 : wholeSeconds) + time_t(offset)
        let millis = Int32(remainder < 0 ? remainder + 1000 : remainder)
        var result = tm()
        gmtime_r(&seconds, &result)
        return (result, millis)
    }

    private static func date(
        _ digits: [UInt8], year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int, millis: Int
    ) -> Date? {
        func number(_ start: Int, _ count: Int) -> Int32? {
            var value: Int32 = 0
            for index in start..<(start + count) {
                let digit = digits[index]
                guard digit >= 0x30, digit <= 0x39 else { return nil }
                value = value * 10 + Int32(digit - 0x30)
            }
            return value
        }
        guard let y = number(year, 4), let mo = number(month, 2), let d = number(day, 2),
            let h = number(hour, 2), let mi = number(minute, 2), let s = number(second, 2),
            let ms = number(millis, 3)
        else { return nil }
        var parts = tm()
        parts.tm_year = y - 1900
        parts.tm_mon = mo - 1
        parts.tm_mday = d
        parts.tm_hour = h
        parts.tm_min = mi
        parts.tm_sec = s
        let seconds = timegm(&parts)
        guard seconds != -1 || (y == 1969) else { return nil }
        // Same arithmetic as `truncated`, so a parsed date equals the record's original date.
        return Date(timeIntervalSince1970: TimeInterval(Int64(seconds) * 1000 + Int64(ms)) / 1000)
    }
}
