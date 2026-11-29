from pathlib import Path
import re

root=Path(".")
out=Path("/mnt/files/mj/نتيجة/189-CLEANUP-CLOUD-AUDIT.txt")
lines=["MJ-Wallpaper | CLEANUP AND CLOUD AUDIT"]

def extract_methods(path, names):
    if not path.is_file():
        lines.append("\nMISSING FILE | "+str(path))
        return
    s=path.read_text(encoding="utf-8")
    lines.append("\n===== "+str(path)+" =====")
    for name in names:
        m=re.search(r'^[ \t]*(?:private[ \t]+)?func[ \t]+'+re.escape(name)+r'\b',s,re.M)
        if not m:
            lines.append("\nMISSING METHOD | "+name)
            continue
        nxt=re.search(r'^[ \t]*(?:(?:private|fileprivate|public|internal)[ \t]+)?(?:func|var|let)[ \t]+',s[m.end():],re.M)
        end=m.end()+nxt.start() if nxt else len(s)
        lines.append("\n--- "+name+" ---\n"+s[m.start():end].rstrip())

main=root/"Sources/App/Store.swift"
extract_methods(main,["cleanUnusedFiles","delete","deleteOutput","releaseThumbnail"])

cloud=Path("/mnt/files/mj/كلاود")
if cloud.exists():
    lines.append("\n===== CLOUD FILE INVENTORY =====")
    for p in sorted(cloud.rglob("*")):
        if p.is_file() and p.name in ("Store.swift","ThumbnailService.swift"):
            lines.append("\nCLOUD FILE | "+str(p))
            if p.name=="Store.swift":
                extract_methods(p,["cleanUnusedFiles","delete","reconcileInterruptedDeliveries"])
            else:
                extract_methods(p,["makeThumbnail","createThumbnail","writeThumbnail"])
else:
    lines.append("\nCLOUD DIRECTORY MISSING")

thumb=root/"Sources/Engine/ThumbnailService.swift"
if thumb.is_file():
    lines.append("\n===== MAIN THUMBNAIL SERVICE =====")
    lines.append(thumb.read_text(encoding="utf-8"))
else:
    lines.append("\nMAIN THUMBNAIL SERVICE MISSING")

out.parent.mkdir(parents=True,exist_ok=True)
out.write_text("\n".join(lines),encoding="utf-8")
print("REPORT CREATED")
