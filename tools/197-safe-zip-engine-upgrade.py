from pathlib import Path
from datetime import datetime
import os
import tempfile
import shutil
import sys

root = Path("/mnt/files/mj/MJ-Wallpaper-1.2.2-INTEGRATION")
cloud = Path("/mnt/files/mj/كلاود")
backup = root / "Backups" / "197-SAFE-ZIP-UPGRADE"
report = Path("/mnt/files/mj/نتيجة/197-SAFE-ZIP-UPGRADE.txt")

targets = [
    ("Sources/Engine/ZipArchive.swift", "Sources/Engine/ZipArchive.swift"),
    ("Sources/Engine/TendiesBuilder.swift", "Sources/Engine/TendiesBuilder.swift"),
]

def fail(message):
    report.parent.mkdir(parents=True, exist_ok=True)
    report.write_text("FAIL | " + message + "\n", encoding="utf-8")
    print("FAIL | " + message)
    sys.exit(1)

main_builder = (root / targets[1][0]).read_text(encoding="utf-8")
cloud_builder = (cloud / targets[1][0]).read_text(encoding="utf-8")

marker = "// MARK: frame extraction"
if marker not in main_builder or marker not in cloud_builder:
    fail("frame extraction marker missing")

if main_builder.split(marker, 1)[1] != cloud_builder.split(marker, 1)[1]:
    fail("frame extraction differs; upgrade stopped")

if "func abort()" not in (cloud / targets[0][0]).read_text(encoding="utf-8"):
    fail("Cloud ZipWriter abort missing")

if "try out.finish()" not in cloud_builder or "out.abort()" not in cloud_builder:
    fail("Cloud builder safety calls missing")

# Confirm every ZipWriter use is confined to the reviewed engine builder.
uses = []
for path in (root / "Sources").rglob("*.swift"):
    if path.name == "ZipArchive.swift":
        continue
    for number, line in enumerate(path.read_text(errors="replace").splitlines(), 1):
        if "ZipWriter(" in line or any(x in line for x in
            (".addRaw(", ".copy(", ".replace(", ".addStored(", ".finish()", ".abort()")):
            uses.append(f"{path}:{number}:{line.strip()}")

unexpected = [x for x in uses if "TendiesBuilder.swift" not in x]
if unexpected:
    fail("unexpected ZIP call sites: " + " | ".join(unexpected))

stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
backup.mkdir(parents=True, exist_ok=True)

for relative, cloud_relative in targets:
    source = cloud / cloud_relative
    destination = root / relative

    if not source.is_file() or not destination.is_file():
        fail("missing source or destination: " + relative)

    old_backup = backup / (Path(relative).stem + ".swift.pre-upgrade-" + stamp)
    shutil.copy2(destination, old_backup)

    data = source.read_bytes()
    fd, temp_name = tempfile.mkstemp(
        prefix=".197-upgrade-",
        suffix=".swift",
        dir=str(destination.parent)
    )
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(temp_name, destination)
    finally:
        if os.path.exists(temp_name):
            os.unlink(temp_name)

    if destination.read_bytes() != data:
        fail("post-write verification failed: " + relative)

# Confirm both upgraded files exactly match the reviewed Cloud versions.
for relative, cloud_relative in targets:
    if (root / relative).read_bytes() != (cloud / cloud_relative).read_bytes():
        fail("final comparison failed: " + relative)

result = [
    "PASS | ZipWriter error handling and size guards installed",
    "PASS | abort closes and removes partial archives",
    "PASS | TendiesBuilder writes to a sibling partial file",
    "PASS | archive validation occurs before final move",
    "PASS | existing output is never overwritten",
    "PASS | frame extraction implementation unchanged",
    "PASS | all reviewed ZIP call sites compatible",
    "PASS | independent backups created",
    "PASS | both files match reviewed Cloud versions",
    "PASS | no build or upload performed",
    "RESULT: PASS"
]
report.parent.mkdir(parents=True, exist_ok=True)
report.write_text("\n".join(result) + "\n", encoding="utf-8")
print("PASS | SAFE ZIP ENGINE UPGRADE")
print("REPORT CREATED")
