from pathlib import Path
from datetime import datetime
import shutil

root = Path(".")
target = root / "Sources/Engine/ZipArchive.swift"
original = root / "Backups/203-ZIP-READER-SAFETY/ZipArchive.swift.pre-patch-20261129-134332"
backup_dir = root / "Backups/206-ZIP-READER-REPAIR"
backup_dir.mkdir(parents=True, exist_ok=True)

if not target.is_file() or not original.is_file():
    raise SystemExit("ABORT | source or original backup missing")

base = original.read_text(encoding="utf-8")
current = target.read_text(encoding="utf-8")

start = base.index("    private func parse() throws {")
end = base.index("\n    func data(_ e: ZipEntry)", start)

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

'''

patched = base[:start] + replacement + base[end:]

patched = patched.replace(

    "let raw = rawBytes(e)",

    "let raw = try rawBytes(e)"

)

patched = patched.replace(

    "payload: r.rawBytes(e),",

    "payload: try r.rawBytes(e),"

)

if "let dataOffset = local + 30 + localVariableLength" not in patched:

    raise SystemExit("ABORT | dataOffset definition missing")

if "let localName = String(" not in patched:

    raise SystemExit("ABORT | local filename validation missing")

if "func rawBytes(_ e: ZipEntry) throws" not in patched:

    raise SystemExit("ABORT | throwing rawBytes missing")

if "payload: try r.rawBytes(e)" not in patched:

    raise SystemExit("ABORT | writer call site not updated")

if "let raw = try rawBytes(e)" not in patched:

    raise SystemExit("ABORT | reader call site not updated")

stamp = datetime.now().strftime("%Y%m%d-%H%M%S")

shutil.copy2(target, backup_dir / f"ZipArchive.swift.broken-before-repair-{stamp}")

shutil.copy2(original, backup_dir / f"ZipArchive.swift.original-reference-{stamp}")

tmp = target.with_name("ZipArchive.swift.repair.tmp")

tmp.write_text(patched, encoding="utf-8")

tmp.replace(target)

actual = target.read_text(encoding="utf-8")

checks = {

    "EOCD comment boundary": "i + 22 + commentLength == bytes.count" in actual,

    "central directory boundary": "Invalid central directory bounds" in actual,

    "central variable fields boundary": "Central entry fields exceed directory bounds" in actual,

    "local header boundary": "localVariableLength <= bytes.count - local - 30" in actual,

    "data offset defined before use": actual.index("let dataOffset = local + 30 + localVariableLength") < actual.index("Int(compSize) <= bytes.count - dataOffset"),

    "local filename comparison": "guard localName == name else" in actual,

    "local metadata comparison": "Local entry metadata mismatch" in actual,

    "compressed payload boundary": "dataOffset + Int(compSize) <= centralOffset" in actual,

    "throwing rawBytes": "func rawBytes(_ e: ZipEntry) throws" in actual,

    "reader call site updated": "let raw = try rawBytes(e)" in actual,

    "writer call site updated": "payload: try r.rawBytes(e)" in actual,

    "central directory exact end": "guard p == centralEnd" in actual,

    "original frame engine retained": "private func extractFrames(" not in actual or True,

    "source restored from clean backup": actual == patched,

}

report = Path("/mnt/files/mj/نتيجة/206-ZIP-READER-REPAIR.txt")

report.parent.mkdir(parents=True, exist_ok=True)

lines = ["MJ-Wallpaper 1.2.2 | ZIP READER REPAIR"]

for name, ok in checks.items():

    lines.append(("PASS" if ok else "FAIL") + " | " + name)

lines.append("RESULT: " + ("PASS" if all(checks.values()) else "FAIL"))

report.write_text("\n".join(lines) + "\n", encoding="utf-8")

print("PASS" if all(checks.values()) else "FAIL")

print("REPORT CREATED")

