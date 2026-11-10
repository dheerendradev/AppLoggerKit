import Foundation

/// Reads newline-terminated lines from a file in fixed-size chunks.
///
/// A final line without a newline is treated as still being written and is not returned.
struct LineReader {
    struct Line {
        var data: Data
        /// Offset just past this line's newline: where the next line starts.
        var nextOffset: UInt64
    }

    private let handle: FileHandle
    private let chunkSize: Int
    private var buffer = Data()
    private var bufferStart: UInt64
    private var isAtEnd = false

    init(url: URL, offset: UInt64 = 0, chunkSize: Int = 64 * 1024) throws {
        handle = try FileHandle(forReadingFrom: url)
        try handle.seek(toOffset: offset)
        bufferStart = offset
        self.chunkSize = chunkSize
    }

    mutating func next() throws -> Line? {
        while true {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let length = newline - buffer.startIndex
                let line = buffer[buffer.startIndex..<newline]
                buffer = buffer[(newline + 1)...]
                bufferStart += UInt64(length + 1)
                return Line(data: Data(line), nextOffset: bufferStart)
            }
            guard !isAtEnd else { return nil }
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty {
                isAtEnd = true
            } else {
                buffer = buffer.isEmpty ? chunk : Data(buffer) + chunk
            }
        }
    }

    func close() {
        try? handle.close()
    }
}
