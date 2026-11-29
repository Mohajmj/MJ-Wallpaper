from pathlib import Path

roots = [
    ("CLOUD", Path("/mnt/files/mj/كلاود")),
    ("MAIN", Path("/mnt/files/mj/MJ-Wallpaper-1.2.2-INTEGRATION")),
]

out = Path("/mnt/files/mj/نتيجة/195-ZIPARCHIVE-REVIEW.txt")
parts = []

for label, root in roots:
    parts.append(f"===== {label} =====")
    matches = list(root.rglob("ZipArchive.swift"))
    if not matches:
        parts.append("FILE NOT FOUND")
        continue
    for path in matches:
        if "Backups" in path.parts:
            continue
        parts.append(f"\n--- {path} ---")
        try:
            parts.append(path.read_text(errors="replace"))
        except Exception as e:
            parts.append(f"READ ERROR: {e}")

out.parent.mkdir(parents=True, exist_ok=True)
out.write_text("\n".join(parts), encoding="utf-8")
print("REPORT CREATED")
