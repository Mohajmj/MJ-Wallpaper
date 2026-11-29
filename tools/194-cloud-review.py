from pathlib import Path
import re

cloud = Path("/mnt/files/mj/كلاود")
root = Path(".")
out = Path("/mnt/files/mj/نتيجة/194-CLOUD-REVIEW.txt")
report = ["MJ-Wallpaper | CLOUD SOURCE REVIEW"]

if not cloud.exists():
    report.append("CLOUD DIRECTORY MISSING")
else:
    files = sorted(p for p in cloud.rglob("*") if p.is_file())
    report += ["", "===== CLOUD INVENTORY ====="]
    report += [f"{p.relative_to(cloud)} | {p.stat().st_size} bytes" for p in files]

    targets = [
        "Store.swift", "ThumbnailService.swift", "TendiesBuilder.swift",
        "project.yml", "build-ipa.yml", "TEST-REPORT.md", "README-AR.md"
    ]
    symbols = [
        "loadWallpaperMeta", "persistWallpaperMeta",
        "cleanUnusedFiles", "delete", "deliver",
        "commitDelivery", "reconcileInterruptedDeliveries",
        "releaseThumbnail", "enqueuePending", "savePending",
        "writeJournal", "readJournal", "beginDelivery", "endDelivery",
        "rollbackDeliveredFile"
    ]

    for target in targets:
        matches = [p for p in files if p.name == target]
        for cp in matches:
            report += ["", f"===== CLOUD FILE: {cp.relative_to(cloud)} ====="]
            if cp.suffix not in [".swift", ".yml", ".md", ".sh"]:
                continue
            text = cp.read_text(encoding="utf-8", errors="replace")
            if cp.name != "Store.swift":
                report.append(text[:18000])
                if len(text) > 18000:
                    report.append("[TRUNCATED]")
                continue

            lines = text.splitlines()
            found = set()
            for i, line in enumerate(lines):
                for symbol in symbols:
                    if symbol in line and re.search(r"\b(func|var|private func|static func)\b", line):
                        start = i
                        depth = 0
                        opened = False
                        end = min(len(lines), i + 220)
                        for j in range(i, end):
                            depth += lines[j].count("{") - lines[j].count("}")
                            if "{" in lines[j]:
                                opened = True
                            if opened and depth <= 0:
                                end = j + 1
                                break
                        key = (symbol, start)
                        if key not in found:
                            found.add(key)
                            report += [
                                "",
                                f"--- {symbol} | lines {start+1}-{end} ---",
                                "\n".join(f"{k+1}: {lines[k]}" for k in range(start, end))
                            ]

            if not found:
                report.append("No targeted functions found; first 120 lines:")
                report.append("\n".join(f"{i+1}: {x}" for i, x in enumerate(lines[:120])))

# Current main versions for direct comparison
for rel in ["Sources/App/Store.swift", "Sources/Engine/ThumbnailService.swift"]:
    p = root / rel
    if p.exists():
        report += ["", f"===== CURRENT MAIN: {rel} ====="]
        lines = p.read_text(encoding="utf-8", errors="replace").splitlines()
        if rel.endswith("Store.swift"):
            for i, line in enumerate(lines):
                if any(x in line for x in [
                    "func loadWallpaperMeta", "func persistWallpaperMeta",
                    "func cleanUnusedFiles", "func delete(",
                    "func deliver(", "func reconcileInterruptedDeliveries",
                    "func releaseThumbnail", "func savePending("
                ]):
                    report.append(f"{i+1}: {line.strip()}")
        else:
            report.append("\n".join(f"{i+1}: {x}" for i, x in enumerate(lines)))

out.parent.mkdir(parents=True, exist_ok=True)
out.write_text("\n".join(report), encoding="utf-8")
print("REPORT CREATED")
