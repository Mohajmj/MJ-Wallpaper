from pathlib import Path
s=Path("Sources/App/Store.swift").read_text(encoding="utf-8")
terms=[
    "private let metaURL",
    "private var metaLoadFailed",
    "private let pendingURL",
    "init(baseDirectory",
    "loadWallpaperMeta()",
    "loadPendingWallpapers()",
    "reconcileInterruptedDeliveries()",
    "func updatePendingName",
    "func rollbackDeliveredFile",
    "func pendingFile",
    "func record(",
    "func deliver("
]
out=["MJ-Wallpaper | JOURNAL INTEGRATION MAP"]
for term in terms:
    positions=[]
    pos=0
    while True:
        pos=s.find(term,pos)
        if pos<0: break
        positions.append(s.count("\n",0,pos)+1)
        pos+=len(term)
    out.append(term+" | "+(",".join(map(str,positions)) if positions else "NOT FOUND"))

for term in ["private let metaURL","init(baseDirectory","func updatePendingName","func rollbackDeliveredFile"]:
    pos=s.find(term)
    if pos>=0:
        line=s.count("\n",0,pos)
        lines=s.splitlines()
        out.append("\n===== CONTEXT "+term+" =====")
        out.extend(f"{i+1}: {lines[i]}" for i in range(max(0,line-5),min(len(lines),line+19)))

Path("/mnt/files/mj/نتيجة/186-JOURNAL-INTEGRATION-MAP.txt").write_text(
    "\n".join(out),encoding="utf-8"
)
print("REPORT CREATED")
