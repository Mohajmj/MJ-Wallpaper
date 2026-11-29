from pathlib import Path
import shutil,time

main=Path("Sources/Engine/ThumbnailService.swift")
cloud=Path("/mnt/files/mj/كلاود/Sources/Engine/ThumbnailService.swift")
src=main.read_text(encoding="utf-8")
ref=cloud.read_text(encoding="utf-8")

def extract_method(s, signature):
    pos=s.find(signature)
    if pos<0:
        raise RuntimeError("method not found: "+signature)
    start=s.rfind("\n",0,pos)+1
    brace=s.find("{",pos)
    if brace<0:
        raise RuntimeError("method body missing")
    depth=0
    quoted=False
    escaped=False
    for i in range(brace,len(s)):
        c=s[i]
        if quoted:
            if escaped: escaped=False
            elif c=="\\": escaped=True
            elif c=='"': quoted=False
            continue
        if c=='"':
            quoted=True
        elif c=="{":
            depth+=1
        elif c=="}":
            depth-=1
            if depth==0:
                return start,i+1,s[start:i+1]
    raise RuntimeError("unbalanced method")

sig="private static func write(_ image: CGImage, to url: URL)"
a,b,old=extract_method(src,sig)
_,_,new=extract_method(ref,sig)

required=[
    "createDirectory(at: dir",
    'appendingPathComponent(".tmp-" + UUID().uuidString)',
    "defer { try? fm.removeItem(at: tmp) }",
    "CGImageDestinationFinalize(dest)",
    "size.intValue > 0",
    "fm.replaceItemAt(url, withItemAt: tmp)",
    "fm.moveItem(at: tmp, to: url)"
]
if not all(x in new for x in required):
    raise RuntimeError("cloud method did not pass safety checks")
if "try? FileManager.default.removeItem(at: url)" in old:
    pass
else:
    raise RuntimeError("unexpected current implementation; stop")

updated=src[:a]+new+src[b:]
backup=Path("Backups")
backup.mkdir(exist_ok=True)
stamp=time.strftime("%Y%m%d-%H%M%S")
bak=backup/("ThumbnailService.swift.pre-atomic-write-"+stamp)
if bak.exists():
    raise RuntimeError("backup collision")
shutil.copy2(main,bak)

tmp=main.with_suffix(".swift.tmp")
tmp.write_text(updated,encoding="utf-8")
tmp.replace(main)

check=main.read_text(encoding="utf-8")
_,_,installed=extract_method(check,sig)
checks={
"atomic replacement": "fm.replaceItemAt(url, withItemAt: tmp)" in installed,
"old thumbnail preserved on failure": "catch {\n            return false" in installed,
"temporary file cleanup": "defer { try? fm.removeItem(at: tmp) }" in installed,
"temporary output validation": "size.intValue > 0" in installed,
"new-file move fallback": "fm.moveItem(at: tmp, to: url)" in installed,
"backup exists": bak.is_file() and bak.stat().st_size>0
}
report=["MJ-Wallpaper | THUMBNAIL ATOMIC WRITE"]
report += [("PASS" if v else "FAIL")+" | "+k for k,v in checks.items()]
report.append("RESULT: "+("PASS" if all(checks.values()) else "FAIL"))
Path("/mnt/files/mj/نتيجة/191-THUMBNAIL-ATOMIC-WRITE.txt").write_text(
    "\n".join(report),encoding="utf-8"
)
if not all(checks.values()):
    raise SystemExit("STOP | verification failed")
print("PATCH APPLIED")
print("BACKUP CREATED")
print("REPORT CREATED")
