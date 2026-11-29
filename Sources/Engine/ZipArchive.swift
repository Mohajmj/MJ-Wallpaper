import Foundation
import Compression

// Minimal ZIP reader/writer (no external dependencies, no Zip64).
// Reader keeps raw (still-compressed) bytes so untouched template entries
// are copied byte-for-byte, mirroring the original Python engine behaviour
// (entries kept as-is, only main.caml replaced, frames appended STORED).

enum ZipError: Error, LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let m) = self { return m }; return nil }
}

struct ZipEntry {
    var name: String
    var flags: UInt16
    var method: UInt16
    var dosTime: UInt16
    var dosDate: UInt16
    var crc: UInt32
    var compSize: UInt32
    var size: UInt32
    var externalAttrs: UInt32
    var versionMadeBy: UInt16
    var dataOffset: Int
}

enum CRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
        return c
    }
    static func update(_ crc: UInt32, _ bytes: [UInt8]) -> UInt32 {
        var c = ~crc
        for b in bytes { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return ~c
    }
    static func of(_ bytes: [UInt8]) -> UInt32 { update(0, bytes) }
}

private func u16(_ b: [UInt8], _ i: Int) -> UInt16 { UInt16(b[i]) | (UInt16(b[i + 1]) << 8) }
private func u32(_ b: [UInt8], _ i: Int) -> UInt32 {
    UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24)
}

final class ZipReader {
    let bytes: [UInt8]
    private(set) var entries: [ZipEntry] = []

    init(url: URL) throws {
        bytes = [UInt8](try Data(contentsOf: url))
        try parse()
    }

    private func parse() throws {
        guard bytes.count >= 22 else {
            throw ZipError.invalid("Not a zip file")
        }

        var eocd = -1
        var i = bytes.count - 22
        let lowest = max(0, bytes.count - 22 - 65535)

        while i >= lowest {
            if u32(bytes, i) == 0x06054b50 {
                let commentLength = Int(u16(bytes, i + 20))
                if i + 22 + commentLength == bytes.count {
                    eocd = i
                    break
                }
            }
            i -= 1
        }

        guard eocd >= 0 else {
            throw ZipError.invalid("End of central directory not found or invalid comment length")
        }

        guard u16(bytes, eocd + 4) == 0,
              u16(bytes, eocd + 6) == 0 else {
            throw ZipError.invalid("Multi-disk ZIP is not supported")
        }

        let diskCount = Int(u16(bytes, eocd + 8))
        let count = Int(u16(bytes, eocd + 10))
        guard diskCount == count else {
            throw ZipError.invalid("Inconsistent ZIP entry count")
        }

        let centralSize = Int(u32(bytes, eocd + 12))
        let centralOffset = Int(u32(bytes, eocd + 16))

        guard centralOffset <= eocd,
              centralSize <= eocd - centralOffset,
              centralOffset + centralSize == eocd else {
            throw ZipError.invalid("Invalid central directory bounds")
        }

        var p = centralOffset
        let centralEnd = centralOffset + centralSize

        for _ in 0..<count {
            guard p <= centralEnd,
                  centralEnd - p >= 46,
                  u32(bytes, p) == 0x02014b50 else {
                throw ZipError.invalid("Bad central directory")
            }

            let flags = u16(bytes, p + 8)
            let method = u16(bytes, p + 10)
            let crc = u32(bytes, p + 16)
            let compSize = u32(bytes, p + 20)
            let size = u32(bytes, p + 24)
            let nameLen = Int(u16(bytes, p + 28))
            let extraLen = Int(u16(bytes, p + 30))
            let commentLen = Int(u16(bytes, p + 32))
            let local = Int(u32(bytes, p + 42))

            let variableLength = nameLen + extraLen + commentLen
            guard variableLength <= centralEnd - p - 46 else {
                throw ZipError.invalid("Central entry fields exceed directory bounds")
            }

            let nameStart = p + 46
            let nameEnd = nameStart + nameLen
            let name = String(decoding: bytes[nameStart..<nameEnd], as: UTF8.self)

            guard method == 0 || method == 8 else {
                throw ZipError.invalid("Unsupported method \(method)")
            }

            guard (flags & 0x0001) == 0 else {
                throw ZipError.invalid("Encrypted ZIP entries are not supported")
            }

            guard local < centralOffset,
                  local <= bytes.count,
                  bytes.count - local >= 30,
                  u32(bytes, local) == 0x04034b50 else {
                throw ZipError.invalid("Bad local header for \(name)")
            }

            let localFlags = u16(bytes, local + 6)
            let localMethod = u16(bytes, local + 8)
            let localNameLen = Int(u16(bytes, local + 26))
            let localExtraLen = Int(u16(bytes, local + 28))

            guard localFlags == flags, localMethod == method else {

                throw ZipError.invalid("Local header mismatch for \(name)")

            }

            let localVariableLength = localNameLen + localExtraLen

            guard localVariableLength <= bytes.count - local - 30 else {

                throw ZipError.invalid("Local header fields exceed archive bounds")

            }

            let localNameStart = local + 30

            let localNameEnd = localNameStart + localNameLen

            let localName = String(

                decoding: bytes[localNameStart..<localNameEnd],

                as: UTF8.self

            )

            guard localName == name else {

                throw ZipError.invalid("Local filename mismatch for \(name)")

            }

            let dataOffset = local + 30 + localVariableLength

            guard dataOffset <= bytes.count,

                  Int(compSize) <= bytes.count - dataOffset,

                  dataOffset + Int(compSize) <= centralOffset else {

                throw ZipError.invalid("Entry data exceeds archive bounds for \(name)")

            }

            if (flags & 0x0008) == 0 {

                guard u32(bytes, local + 14) == crc,

                      u32(bytes, local + 18) == compSize,

                      u32(bytes, local + 22) == size else {

                    throw ZipError.invalid("Local entry metadata mismatch for \(name)")

                }

            }

            entries.append(ZipEntry(

                name: name,

                flags: flags,

                method: method,

                dosTime: u16(bytes, p + 12),

                dosDate: u16(bytes, p + 14),

                crc: crc,

                compSize: compSize,

                size: size,

                externalAttrs: u32(bytes, p + 38),

                versionMadeBy: u16(bytes, p + 4),

                dataOffset: dataOffset

            ))

            p += 46 + variableLength

        }

        guard p == centralEnd else {

            throw ZipError.invalid("Central directory size mismatch")

        }

    }

    func rawBytes(_ e: ZipEntry) throws -> [UInt8] {

        guard e.dataOffset >= 0,

              e.dataOffset <= bytes.count,

              Int(e.compSize) <= bytes.count - e.dataOffset else {

            throw ZipError.invalid("Entry data is outside archive bounds: \(e.name)")

        }

        return Array(bytes[e.dataOffset..<(e.dataOffset + Int(e.compSize))])

    }


    func data(_ e: ZipEntry) throws -> [UInt8] {
        let raw = try rawBytes(e)
        if e.method == 0 { return raw }
        guard e.method == 8 else { throw ZipError.invalid("Unsupported method \(e.method)") }
        if e.size == 0 { return [] }
        var out = [UInt8](repeating: 0, count: Int(e.size))
        let n = compression_decode_buffer(&out, out.count, raw, raw.count, nil, COMPRESSION_ZLIB)
        guard n == Int(e.size) else { throw ZipError.invalid("Inflate failed for \(e.name)") }
        return out
    }

    func entry(named n: String) -> ZipEntry? { entries.first { $0.name == n } }

    /// Equivalent of Python ZipFile.testzip(): returns first bad entry name or nil.
    func testZip() -> String? {
        for e in entries {
            guard let d = try? data(e), CRC32.of(d) == e.crc else { return e.name }
        }
        return nil
    }
}

final class ZipWriter {
    private let handle: FileHandle
    private let url: URL
    private var offset: UInt64 = 0
    private var central: [UInt8] = []
    private var count = 0
    private var closed = false

    /// Plain ZIP (no Zip64): every size/offset must fit in 32 bits and the entry count in 16 bits.
    private static let maxU32: UInt64 = 0xFFFF_FFFF
    private static let maxEntries = 0xFFFF

    init(url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw ZipError.invalid("Cannot create \(url.lastPathComponent)")
        }
        self.url = url
        handle = try FileHandle(forWritingTo: url)
    }

    private func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
    private func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)] }

    /// Writes an entry whose payload is already in final (possibly compressed) form.
    func addRaw(name: String, flags: UInt16, method: UInt16, dosTime: UInt16, dosDate: UInt16,
                crc: UInt32, size: UInt32, payload: [UInt8], externalAttrs: UInt32, versionMadeBy: UInt16) throws {
        guard !closed else { throw ZipError.invalid("Archive already closed") }
        let nameBytes = Array(name.utf8)
        guard count < ZipWriter.maxEntries else { throw ZipError.invalid("Too many entries for plain ZIP") }
        guard nameBytes.count <= 0xFFFF else { throw ZipError.invalid("Entry name too long") }
        guard UInt64(payload.count) <= ZipWriter.maxU32,
              offset + UInt64(30 + nameBytes.count + payload.count) <= ZipWriter.maxU32 else {
            throw ZipError.invalid("Archive exceeds the size supported without Zip64")
        }
        let f = flags & ~UInt16(8) // sizes are known: no data descriptor
        var h: [UInt8] = []
        h += le32(0x04034b50) + le16(20) + le16(f) + le16(method) + le16(dosTime) + le16(dosDate)
        h += le32(crc) + le32(UInt32(payload.count)) + le32(size) + le16(UInt16(nameBytes.count)) + le16(0) + nameBytes
        try handle.write(contentsOf: Data(h))
        try handle.write(contentsOf: Data(payload))

        var c: [UInt8] = []
        c += le32(0x02014b50) + le16(versionMadeBy) + le16(20) + le16(f) + le16(method) + le16(dosTime) + le16(dosDate)
        c += le32(crc) + le32(UInt32(payload.count)) + le32(size) + le16(UInt16(nameBytes.count))
        c += le16(0) + le16(0) + le16(0) + le16(0) + le32(externalAttrs) + le32(UInt32(offset)) + nameBytes
        central += c
        offset += UInt64(h.count + payload.count)
        count += 1
    }

    func copy(_ e: ZipEntry, from r: ZipReader) throws {
        try addRaw(name: e.name, flags: e.flags, method: e.method, dosTime: e.dosTime, dosDate: e.dosDate,
                   crc: e.crc, size: e.size, payload: try r.rawBytes(e), externalAttrs: e.externalAttrs, versionMadeBy: e.versionMadeBy)
    }

    /// Replaces content of an existing entry, keeping its metadata; deflates when it helps.
    func replace(_ e: ZipEntry, with data: [UInt8]) throws {
        guard UInt64(data.count) <= ZipWriter.maxU32 else { throw ZipError.invalid("Entry too large for plain ZIP") }
        var method: UInt16 = 0
        var payload = data
        if e.method == 8, !data.isEmpty {
            var buf = [UInt8](repeating: 0, count: data.count + 1024)
            let n = compression_encode_buffer(&buf, buf.count, data, data.count, nil, COMPRESSION_ZLIB)
            if n > 0 && n < data.count { method = 8; payload = Array(buf[0..<n]) }
        }
        try addRaw(name: e.name, flags: e.flags, method: method, dosTime: e.dosTime, dosDate: e.dosDate,
                   crc: CRC32.of(data), size: UInt32(data.count), payload: payload,
                   externalAttrs: e.externalAttrs, versionMadeBy: e.versionMadeBy)
    }

    /// STORED entry stamped 1980-01-01 00:00 like Python's ZipInfo(name) default.
    func addStored(name: String, data: [UInt8]) throws {
        guard UInt64(data.count) <= ZipWriter.maxU32 else { throw ZipError.invalid("Entry too large for plain ZIP") }
        try addRaw(name: name, flags: 0, method: 0, dosTime: 0, dosDate: 33, crc: CRC32.of(data),
                   size: UInt32(data.count), payload: data, externalAttrs: 0o600 << 16, versionMadeBy: 20)
    }

    /// Writes the central directory and closes the file. Throws if any write or the close fails.
    func finish() throws {
        guard !closed else { throw ZipError.invalid("Archive already closed") }
        guard offset + UInt64(central.count) + 22 <= ZipWriter.maxU32 else {
            abort()
            throw ZipError.invalid("Archive exceeds the size supported without Zip64")
        }
        do {
            let cdOffset = UInt32(offset)
            try handle.write(contentsOf: Data(central))
            var e: [UInt8] = []
            e += le32(0x06054b50) + le16(0) + le16(0) + le16(UInt16(count)) + le16(UInt16(count))
            e += le32(UInt32(central.count)) + le32(cdOffset) + le16(0)
            try handle.write(contentsOf: Data(e))
            closed = true
            try handle.close()
        } catch {
            abort()
            throw error
        }
    }

    /// Closes the handle (if still open) and removes the partial file. Safe to call more than once.
    func abort() {
        if !closed { closed = true; try? handle.close() }
        try? FileManager.default.removeItem(at: url)
    }
}
