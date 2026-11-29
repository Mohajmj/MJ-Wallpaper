from pathlib import Path

p = Path("Sources/Engine/ZipArchive.swift")
s = p.read_text()
checks = [
    ("EOCD signature search", "End of central directory not found" in s),
    ("EOCD comment bounds", "commentLen" in s and "eocd + 22" in s),
    ("central directory bounds", "p + 46 <= bytes.count" in s),
    ("central entry variable fields bounds", "p + 46 + nameLen + extraLen + commentLen <= bytes.count" in s),
    ("local header bounds", "local + 30 <= bytes.count" in s),
    ("local data bounds", "dataOffset + Int(e.compSize) <= bytes.count" in s),
    ("entry size limits", "Int(e.size)" in s),
    ("compression method validation", "Unsupported method" in s),
    ("decompression output length validation", "n == Int(e.size)" in s),
    ("CRC validation", "CRC32.of(d) == e.crc" in s),
    ("central directory offset validation", "p = Int(u32(bytes, eocd + 16))" in s),
    ("local and central header consistency", "localName" in s or "localFlags" in s),
]
lines = ["MJ-Wallpaper 1.2.2 | ZIP READER AUDIT"]
for name, ok in checks:
    lines.append(("PASS" if ok else "REVIEW") + " | " + name)
lines.append("REVIEW ITEMS: " + str(sum(not ok for _, ok in checks)))
out = Path("/mnt/files/mj/نتيجة/199-ZIP-READER-AUDIT.txt")
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("REPORT CREATED")
