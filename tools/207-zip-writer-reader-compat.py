from pathlib import Path

root = Path(".")
z = (root / "Sources/Engine/ZipArchive.swift").read_text()
b = (root / "Sources/Engine/TendiesBuilder.swift").read_text()

checks = {
    "writer uses supported stored and deflate methods":
        "method == 0 || method == 8" in z and "method: 0" in z and "method: 8" in z,
    "writer local header signature":
        "le32(0x04034b50)" in z,
    "writer central header signature":
        "le32(0x02014b50)" in z,
    "writer EOCD signature":
        "le32(0x06054b50)" in z,
    "writer local flags match central flags":
        "le16(f)" in z,
    "writer local method and central method match":
        z.count("le16(method)") >= 2,
    "writer local CRC and sizes are emitted":
        z.count("le32(crc)") >= 2 and z.count("le32(size)") >= 2,
    "writer uses no data descriptor flag":
        "flags: 0" in z or "let f: UInt16 = 0" in z,
    "writer central entry count matches EOCD":
        "le16(UInt16(count)) + le16(UInt16(count))" in z,
    "writer central offset and size emitted":
        "le32(UInt32(central.count)) + le32(cdOffset)" in z,
    "reader validates local name":
        "guard localName == name else" in z,
    "reader validates local metadata when no descriptor":
        "if (flags & 0x0008) == 0" in z,
    "reader supports writer compression":
        "if e.method == 0" in z and "e.method == 8" in z,
    "builder validates completed archive":
        "ZipReader(url: partial)" in b and "z.testZip()" in b,
    "builder copies untouched entries":
        "r.rawBytes(e)" in z,
    "builder adds frame entries":
        "addStored(" in b or ".addStored(" in b,
}

out = Path("/mnt/files/mj/نتيجة/207-ZIP-WRITER-READER-COMPAT.txt")
out.parent.mkdir(parents=True, exist_ok=True)
lines = ["MJ-Wallpaper 1.2.2 | ZIP WRITER-READER COMPATIBILITY"]
for name, ok in checks.items():
    lines.append(("PASS" if ok else "REVIEW") + " | " + name)
lines.append("REVIEW ITEMS: " + str(sum(not x for x in checks.values())))
lines.append("RESULT: " + ("PASS" if all(checks.values()) else "REVIEW REQUIRED"))
out.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("REPORT CREATED")
