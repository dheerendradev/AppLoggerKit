/// Case-insensitive ASCII substring search over UTF-8 bytes.
///
/// Redaction checks every key and message against short lists of fragments. Foundation's
/// `range(of:options: .caseInsensitive)` and the generic `contains` cost microseconds per call,
/// which dominated the cost of a log call; this loop costs nanoseconds for typical inputs.
/// Non-ASCII bytes are compared exactly, which is fine for the ASCII fragments used here.
enum ASCIISearch {
    static func needle(_ string: String) -> [UInt8] {
        string.utf8.map(lowercase)
    }

    static func contains(_ haystack: String, needle: [UInt8]) -> Bool {
        guard !needle.isEmpty else { return true }
        if let result = haystack.utf8.withContiguousStorageIfAvailable({ search($0, needle) }) { return result }
        return Array(haystack.utf8).withUnsafeBufferPointer { search($0, needle) }
    }

    static func containsAny(_ haystack: String, needles: [[UInt8]]) -> Bool {
        needles.contains { contains(haystack, needle: $0) }
    }

    private static func search(_ bytes: UnsafeBufferPointer<UInt8>, _ needle: [UInt8]) -> Bool {
        let count = bytes.count, length = needle.count
        guard length <= count else { return false }
        let first = needle[0]
        var start = 0
        while start <= count - length {
            if lowercase(bytes[start]) == first {
                var matched = 1
                while matched < length, lowercase(bytes[start + matched]) == needle[matched] { matched += 1 }
                if matched == length { return true }
            }
            start += 1
        }
        return false
    }

    @inline(__always)
    private static func lowercase(_ byte: UInt8) -> UInt8 {
        byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
    }
}
