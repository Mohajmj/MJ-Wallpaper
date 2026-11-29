from pathlib import Path

p = Path("Sources/Engine/ZipArchive.swift")
lines = p.read_text().splitlines()
terms = (
    "struct ZipReader", "class ZipReader",
    "End of central", "EOCD", "eocd",
    "central", "nameLen", "extraLen", "commentLen",
    "dataOffset", "local", "compSize",
    "func read", "func testZip", "func extract"
)

hits = set()
for i, line in enumerate(lines):
    if any(t.lower() in line.lower() for t in terms):
        for n in range(max(0, i-3), min(len(lines), i+5)):
            hits.add(n)

out = Path("/mnt/files/mj/نتيجة/200-ZIP-READER-SOURCE.txt")
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(
    "\n".join(f"{n+1}: {lines[n]}" for n in sorted(hits)) + "\n",
    encoding="utf-8"
)
print("REPORT CREATED")
