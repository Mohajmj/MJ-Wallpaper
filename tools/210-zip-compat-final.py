from pathlib import Path
import zipfile
import struct
import sys
from collections import Counter

ROOT = Path("Reference")
OUT = Path("نتيجة/210-ZIP-COMPAT-FINAL.txt")

lines = ["MJ-Wallpaper 1.2.2 | ZIP COMPATIBILITY FINAL"]
total = 0
bad = 0
methods = Counter()

def check(path):
    global total, bad
    total += 1
    errors = []
    counts = Counter()

    try:
        with zipfile.ZipFile(path, "r") as z:
            broken = z.testzip()
            if broken is not None:
                errors.append("CRC/DECOMPRESSION: " + broken)

            with path.open("rb") as f:
                for info in z.infolist():
                    counts[info.compress_type] += 1
                    methods[info.compress_type] += 1

                    if info.compress_type not in (0, 8):
                        errors.append(f"unsupported method: {info.filename}")

                    if info.flag_bits & 1:
                        errors.append(f"encrypted: {info.filename}")

                    f.seek(info.header_offset)
                    raw = f.read(30)
                    if len(raw) != 30:
                        errors.append(f"short local header: {info.filename}")
                        continue

                    fields = struct.unpack("<IHHHHHIIIHH", raw)
                    sig, ver, flags, method, tm, dt, crc, comp, size, nl, el = fields

                    if sig != 0x04034B50:
                        errors.append(f"bad local signature: {info.filename}")
                        continue

                    name_raw = f.read(nl)
                    f.seek(el, 1)

                    encoding = "utf-8" if flags & 0x800 else "cp437"
                    try:
                        local_name = name_raw.decode(encoding)
                    except UnicodeDecodeError:
                        errors.append(f"invalid local filename encoding: {info.filename}")
                        continue

                    if local_name != info.filename:
                        errors.append(f"local filename mismatch: {info.filename}")
                    if flags != info.flag_bits:
                        errors.append(f"flags mismatch: {info.filename}")
                    if method != info.compress_type:
                        errors.append(f"method mismatch: {info.filename}")

                    if not (flags & 8):
                        if crc != info.CRC:
                            errors.append(f"CRC mismatch: {info.filename}")
                        if comp != info.compress_size:
                            errors.append(f"compressed size mismatch: {info.filename}")
                        if size != info.file_size:
                            errors.append(f"size mismatch: {info.filename}")

        if errors:
            bad += 1
            lines.append(f"FAIL | {path} | {len(errors)} issue(s)")
            lines.extend("  " + e for e in errors[:12])
        else:
            lines.append(
                f"PASS | {path} | entries={sum(counts.values())} "
                f"| methods={dict(counts)}"
            )

    except Exception as e:
        bad += 1
        lines.append(f"FAIL | {path} | {type(e).__name__}: {e}")

files = sorted(ROOT.rglob("*.tendies")) if ROOT.exists() else []

if not files:
    lines.append("FAIL | no .tendies files found under Reference")
    bad += 1
else:
    for p in files:
        check(p)

lines += [
    "",
    f"ARCHIVES={total}",
    f"FAILED={bad}",
    f"METHOD_TOTALS={dict(methods)}",
    "RESULT=" + ("PASS" if total > 0 and bad == 0 else "FAIL"),
]

OUT.parent.mkdir(parents=True, exist_ok=True)
OUT.write_text("\n".join(lines) + "\n", encoding="utf-8")
print(f"REPORT CREATED | {OUT}")
print(f"ARCHIVES={total} | FAILED={bad}")
print("RESULT=" + ("PASS" if total > 0 and bad == 0 else "FAIL"))
