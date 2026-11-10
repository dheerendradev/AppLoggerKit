import Compression
import Foundation

/// A minimal ZIP writer: deflate (or stored, when deflate doesn't help), UTF-8 names, no ZIP64.
///
/// Archives are built in memory, so they are meant for size-limited exports.
struct ZipArchiveWriter {
    private var data = Data()
    private var centralDirectory = Data()
    private var entryCount: UInt16 = 0
    private let date: Date

    init(date: Date = Date()) {
        self.date = date
    }

    mutating func add(name: String, contents: Data) throws {
        guard entryCount < UInt16.max, data.count + contents.count < Int(UInt32.max) else {
            throw FileLogError.exportFailed(reason: "Archive too large")
        }
        let nameData = Data(name.utf8)
        let crc = CRC32.checksum(contents)
        let deflated = Self.deflate(contents)
        let (method, payload): (UInt16, Data) = deflated.map { (8, $0) } ?? (0, contents)
        let (dosTime, dosDate) = Self.dosDateTime(date)
        let offset = UInt32(data.count)

        var local = Data()
        local.append(le: UInt32(0x0403_4B50))
        local.append(le: UInt16(20))  // version needed
        local.append(le: UInt16(1 << 11))  // UTF-8 names
        local.append(le: method)
        local.append(le: dosTime)
        local.append(le: dosDate)
        local.append(le: crc)
        local.append(le: UInt32(payload.count))
        local.append(le: UInt32(contents.count))
        local.append(le: UInt16(nameData.count))
        local.append(le: UInt16(0))
        local.append(nameData)
        data.append(local)
        data.append(payload)

        var central = Data()
        central.append(le: UInt32(0x0201_4B50))
        central.append(le: UInt16(0x031E))  // made by: Unix, 3.0
        central.append(le: UInt16(20))
        central.append(le: UInt16(1 << 11))
        central.append(le: method)
        central.append(le: dosTime)
        central.append(le: dosDate)
        central.append(le: crc)
        central.append(le: UInt32(payload.count))
        central.append(le: UInt32(contents.count))
        central.append(le: UInt16(nameData.count))
        central.append(le: UInt16(0))  // extra
        central.append(le: UInt16(0))  // comment
        central.append(le: UInt16(0))  // disk
        central.append(le: UInt16(0))  // internal attributes
        central.append(le: UInt32(0o100644) << 16)  // external attributes: regular file, rw-r--r--
        central.append(le: offset)
        central.append(nameData)
        centralDirectory.append(central)
        entryCount += 1
    }

    func finish() -> Data {
        var result = data
        let directoryOffset = UInt32(result.count)
        result.append(centralDirectory)
        result.append(le: UInt32(0x0605_4B50))
        result.append(le: UInt16(0))
        result.append(le: UInt16(0))
        result.append(le: entryCount)
        result.append(le: entryCount)
        result.append(le: UInt32(centralDirectory.count))
        result.append(le: directoryOffset)
        result.append(le: UInt16(0))
        return result
    }

    /// Raw deflate via `COMPRESSION_ZLIB`, or `nil` when it doesn't make the data smaller.
    static func deflate(_ input: Data) -> Data? {
        guard !input.isEmpty else { return nil }
        let capacity = input.count + 1024
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { destination in
            input.withUnsafeBytes { source in
                compression_encode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!, capacity,
                    source.bindMemory(to: UInt8.self).baseAddress!, input.count,
                    nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0, written < input.count else { return nil }
        return output.prefix(written)
    }

    private static func dosDateTime(_ date: Date) -> (UInt16, UInt16) {
        let parts = Calendar(identifier: .gregorian).dateComponents(
            in: TimeZone(identifier: "UTC")!, from: date)
        let year: Int = max(1980, parts.year ?? 1980)
        let hour: Int = parts.hour ?? 0
        let minute: Int = parts.minute ?? 0
        let second: Int = parts.second ?? 0
        let month: Int = parts.month ?? 1
        let day: Int = parts.day ?? 1
        let time = (hour << 11) | (minute << 5) | (second / 2)
        let date = ((year - 1980) << 9) | (month << 5) | day
        return (UInt16(truncatingIfNeeded: time), UInt16(truncatingIfNeeded: date))
    }
}

/// Reads archives written by `ZipArchiveWriter`. Used by tests and the sample app.
enum ZipArchiveReader {
    static func entries(of archive: Data) throws -> [String: Data] {
        let bytes = [UInt8](archive)
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        guard bytes.count >= 22,
            let end = stride(from: bytes.count - 22, through: 0, by: -1).first(where: { u32($0) == 0x0605_4B50 })
        else { throw FileLogError.exportFailed(reason: "Not a ZIP archive") }

        var result: [String: Data] = [:]
        var position = u32(end + 16)
        for _ in 0..<u16(end + 10) {
            guard u32(position) == 0x0201_4B50 else {
                throw FileLogError.exportFailed(reason: "Bad central directory")
            }
            let method = u16(position + 10)
            let compressedSize = u32(position + 20)
            let size = u32(position + 24)
            let nameLength = u16(position + 28)
            let extraLength = u16(position + 30)
            let commentLength = u16(position + 32)
            let localOffset = u32(position + 42)
            let name = String(decoding: bytes[(position + 46)..<(position + 46 + nameLength)], as: UTF8.self)
            let dataStart = localOffset + 30 + u16(localOffset + 26) + u16(localOffset + 28)
            let payload = Data(bytes[dataStart..<(dataStart + compressedSize)])
            result[name] = method == 0 ? payload : try inflate(payload, size: size)
            position += 46 + nameLength + extraLength + commentLength
        }
        return result
    }

    private static func inflate(_ input: Data, size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        var output = Data(count: size)
        let written = output.withUnsafeMutableBytes { destination in
            input.withUnsafeBytes { source in
                compression_decode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!, size,
                    source.bindMemory(to: UInt8.self).baseAddress!, input.count,
                    nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw FileLogError.exportFailed(reason: "Corrupt ZIP entry") }
        return output
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
        return value
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}

extension Data {
    fileprivate mutating func append<T: FixedWidthInteger>(le value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
