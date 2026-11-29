from pathlib import Path
from datetime import datetime
import shutil

root = Path(".")
stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
backup = root / "Backups" / "Audit-193"
backup.mkdir(parents=True, exist_ok=True)

changes = {
    Path("README-AR.md"): [
        (
            "نفس الـ workflow يشغّل المحرك بالمحاكي ويقارن بالمحرك المرجعي (job اسمه selftest).",
            "الـ workflow الحالي يبني IPA غير موقّع ويتحقق من محتوياته وإعداداته. لا يشغّل حالياً selftest للمحرك."
        ),
        (
            "Xcode 15+، XcodeGen",
            "Xcode 26 أو أحدث، XcodeGen"
        ),
        (
            "Deployment target = iOS 14.0 (غير مؤكد بالاختبار).",
            "Deployment target = iOS 26.0 (غير مؤكد باختبار الجهاز)."
        )
    ],
    Path("Docs/TEST-REPORT.md"): [
        (
            "تشغيل المحرك الجديد (selftest بالمحاكي معدّ بالـ CI لكن ما اشتغل).",
            "تشغيل المحرك الجديد واختباره على المحاكي؛ لا توجد حالياً خطوة selftest في GitHub Actions."
        )
    ]
}

# Preflight documentation replacements
prepared = {}
for path, pairs in changes.items():
    if not path.is_file():
        raise RuntimeError("MISSING: " + str(path))
    content = path.read_text(encoding="utf-8")
    for old, new in pairs:
        count = content.count(old)
        if count != 1:
            raise RuntimeError(
                f"STOP: {path} expected one occurrence, found {count}: {old}"
            )
        content = content.replace(old, new, 1)
    prepared[path] = content

# Collect source/resource backup snapshots
moves = []
for folder in [Path("Sources"), Path("Resources")]:
    if folder.exists():
        for path in sorted(folder.rglob("*")):
            if path.is_file() and ".pre-" in path.name:
                destination = root / "Backups" / "SourceSnapshots" / path
                if destination.exists():
                    raise RuntimeError("DESTINATION EXISTS: " + str(destination))
                moves.append((path, destination))

# Back up documentation before changing it
doc_backups = {}
for path in prepared:
    target = backup / (path.name + ".pre-" + stamp)
    if target.exists():
        raise RuntimeError("BACKUP EXISTS: " + str(target))
    doc_backups[path] = target

# Apply documentation changes
for path, content in prepared.items():
    doc_backups[path].write_bytes(path.read_bytes())
    temp = path.with_name(path.name + ".193tmp")
    temp.write_text(content, encoding="utf-8")
    temp.replace(path)

# Move snapshots without deleting their contents
for source, destination in moves:
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.move(str(source), str(destination))

# Verify final state
for path, content in prepared.items():
    if path.read_text(encoding="utf-8") != content:
        raise RuntimeError("VERIFY FAILED: " + str(path))

remaining = []
for folder in [Path("Sources"), Path("Resources")]:
    if folder.exists():
        remaining.extend(
            str(p) for p in folder.rglob("*")
            if p.is_file() and ".pre-" in p.name
        )

if remaining:
    raise RuntimeError("SNAPSHOTS REMAIN: " + ", ".join(remaining))

print("PASS | documentation corrected")
print("PASS | documentation backups created")
print("PASS | source/resource snapshots moved: " + str(len(moves)))
print("PASS | original snapshot files preserved")
print("PASS | no build or upload performed")
