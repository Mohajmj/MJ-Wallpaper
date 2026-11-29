from pathlib import Path

root = Path("/mnt/files/mj/MJ-Wallpaper-1.2.2-INTEGRATION")
cloud = Path("/mnt/files/mj/كلاود")
out = Path("/mnt/files/mj/نتيجة/196-ENGINE-ZIP-COMPATIBILITY.txt")
parts = []

targets = [
    ("MAIN TendiesBuilder", root / "Sources/Engine/TendiesBuilder.swift"),
    ("CLOUD TendiesBuilder", cloud / "Sources/Engine/TendiesBuilder.swift"),
]

for label, path in targets:
    parts.append(f"\n===== {label} =====")
    if not path.exists():
        parts.append("FILE NOT FOUND")
        continue
    parts.append(path.read_text(errors="replace"))

for label, base in [("MAIN ZIP CALL SITES", root / "Sources"),
                    ("CLOUD ZIP CALL SITES", cloud / "Sources")]:
    parts.append(f"\n===== {label} =====")
    if not base.exists():
        parts.append("DIRECTORY NOT FOUND")
        continue
    for path in sorted(base.rglob("*.swift")):
        if path.name == "ZipArchive.swift":
            continue
        lines = path.read_text(errors="replace").splitlines()
        hits = [(i, line) for i, line in enumerate(lines, 1)
                if any(token in line for token in
                       ("ZipWriter(", ".addRaw(", ".copy(", ".replace(", ".addStored(", ".finish()", ".abort()"))]
        if hits:
            parts.append(f"\n--- {path} ---")
            for i, line in hits:
                parts.append(f"{i}: {line}")

out.parent.mkdir(parents=True, exist_ok=True)
out.write_text("\n".join(parts), encoding="utf-8")
print("REPORT CREATED")
