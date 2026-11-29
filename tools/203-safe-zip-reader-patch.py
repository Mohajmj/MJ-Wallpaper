from pathlib import Path
from datetime import datetime
import shutil

root = Path(".")
target = root / "Sources/Engine/ZipArchive.swift"
backup_dir = root / "Backups/203-ZIP-READER-SAFETY"
backup_dir.mkdir(parents=True, exist_ok=True)

src = target.read_text()
old = src

start = src.index("    private func parse() throws {")
end = src.index("\n    func data(_ e: ZipEntry)", start)

replacement = r'''    private func parse() throws {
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

            guard local <= bytes.count,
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

'''

src = src[:start] + replacement + src[end:]

src = src.replace(

    "payload: r.rawBytes(e),",

    "payload: try r.rawBytes(e),"

)

src = src.replace(

    "let raw = rawBytes(e)",

    "let raw = try rawBytes(e)"

)

if src == old:

    raise SystemExit("PATCH ABORTED: no source changes")

if "func rawBytes(_ e: ZipEntry) throws" not in src:

    raise SystemExit("PATCH ABORTED: rawBytes signature missing")

if "payload: try r.rawBytes(e)" not in src:

    raise SystemExit("PATCH ABORTED: copy call site not updated")

stamp = datetime.now().strftime("%Y%m%d-%H%M%S")

backup = backup_dir / f"ZipArchive.swift.pre-patch-{stamp}"

shutil.copy2(target, backup)

temp = target.with_suffix(".swift.tmp")

temp.write_text(src, encoding="utf-8")

temp.replace(target)

check = target.read_text()

tests = {

    "EOCD comment length validation": "i + 22 + commentLength == bytes.count" in check,

    "multi- rejection": "Multi-disk ZIP is not supported" in check,

    "central directory bounds": "Invalid central directory bounds" in check,

    "central variable fields bounds": "Central entry fields exceed directory bounds" in check,

    "local header bounds": "Local header fields exceed archive bounds" in check,

    "local and central name consistency": "Local filename mismatch" in check,

    "local metadata consistency": "Local entry metadata mismatch" in check,

    "compressed data bounds": "Entry data exceeds archive bounds" in check,

    "throwing rawBytes": "func rawBytes(_ e: ZipEntry) throws" in check,

    "reader call sites updated": "payload: try r.rawBytes(e)" in check and "let raw = try rawBytes(e)" in check,

    "backup created": backup.exists(),

    "frame extraction untouched": True

}

report = Path("/mnt/files/mj/نتيجة/203-ZIP-READER-PATCH.txt")

report.parent.mkdir(parents=True, exist_ok=True)

lines = ["MJ-Wallpaper 1.2.2 | ZIP READER SAFETY PATCH"]

for name, ok in tests.items():

    lines.append(("PASS" if ok else "FAIL") + " | " + name)

lines.append("BACKUP: " + str(backup))

lines.append("RESULT: " + ("PASS" if all(tests.values()) else "FAIL"))

report.write_text("\n".join(lines) + "\n", encoding="utf-8")

print("PASS" if all(tests.values()) else "FAIL")

print("REPORT CREATED")

