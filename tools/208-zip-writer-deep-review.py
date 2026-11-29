from pathlib import Path
import zipfile

root = Path(".")
src = root / "Sources/Engine/ZipArchive.swift"
text = src.read_text(encoding="utf-8").splitlines()
out = Path("/mnt/files/mj/نتيجة/208-ZIP-WRITER-DEEP-REVIEW.txt")
lines = ["MJ-Wallpaper 1.2.2 | ZIP WRITER DEEP REVIEW"]

terms = ("class ZipWriter", "struct ZipWriter", "func addRaw",
         "func addStored", "func finish", "func abort",
         "func copy", "func testZip", "func write")
hits = [i for i, line in enumerate(text) if any(t in line for t in terms)]

lines.append("\n===== WRITER SOURCE =====")
shown = set()
for i in hits:
    start, end = max(0, i-3), min(len(text), i+34)
    for n in range(start, end):
        if n not in shown:
            lines.append(f"{n+1}: {text[n]}")
            shown.add(n)
    lines.append("---")

lines.append("\n===== REFERENCE TENDIES ZIP METADATA =====")
refs = sorted((root / "Reference").rglob("*.tendies")) if (root / "Reference").exists() else []
if not refs:
    lines.append("NO_REFERENCE_TENDIES_FOUND")
for path in refs:
    lines.append(f"\nFILE: {path}")
    try:
        with zipfile.ZipFile(path, "r") as z:
            for info in z.infolist():
                lines.append(
                    f"ENTRY {info.filename!r} | method={info.compress_type} "
                    f"| flags={info.flag_bits:#06x} | compressed={info.compress_size} "
                    f"| size={info.file_size} | crc={info.CRC:#010x} "
                    f"| header_offset={info.header_offset}"
                )
                with path.open("rb") as f:
                    f.seek(info.header_offset)
                    h = f.read(30)
                if len(h) == 30 and h[:4] == b"PK\x03\x04":
                    name_len = int.from_bytes(h[26:28], "little")
                    extra_len = int.from_bytes(h[28:30], "little")
                    lines.append(
                        f"  LOCAL flags={int.from_bytes(h[6:8],'little'):#06x} "
                        f"method={int.from_bytes(h[8:10],'little')} "
                        f"name_len={name_len} extra_len={extra_len} "
                        f"local_crc={int.from_bytes(h[14:18],'little'):#010x} "
                        f"local_comp={int.from_bytes(h[18:22],'little')} "
                        f"local_size={int.from_bytes(h[22:26],'little')}"
                    )
            bad = z.testzip()
            lines.append("PYTHON ZIP TEST: " + ("PASS" if bad is None else "FAIL " + str(bad)))
    except Exception as e:
        lines.append("ZIP READ ERROR: " + repr(e))

out.parent.mkdir(parents=True, exist_ok=True)
out.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("REPORT CREATED")
