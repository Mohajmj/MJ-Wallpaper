from pathlib import Path

main=Path("Sources/App/Store.swift")
cloud=Path("/mnt/files/mj/كلاود/Sources/App/Store.swift")
out=Path("/mnt/files/mj/نتيجة/190-FINAL-CLEANUP-CONTEXT.txt")
lines=["MJ-Wallpaper | FINAL CLEANUP CONTEXT"]

def method(path,name):
    if not path.exists():
        lines.append("\nMISSING FILE "+str(path))
        return
    s=path.read_text(encoding="utf-8")
    token="func "+name+"("
    pos=s.find(token)
    if pos<0:
        lines.append("\nMISSING METHOD "+str(path)+" | "+name)
        return
    start=s.rfind("\n",0,pos)+1
    brace=s.find("{",pos)
    if brace<0:
        lines.append("\nINVALID METHOD "+name)
        return
    depth=0
    in_string=False
    escaped=False
    end=None
    for i in range(brace,len(s)):
        c=s[i]
        if in_string:
            if escaped: escaped=False
            elif c=="\\": escaped=True
            elif c=='"': in_string=False
            continue
        if c=='"':
            in_string=True
        elif c=="{":
            depth+=1
        elif c=="}":
            depth-=1
            if depth==0:
                end=i+1
                break
    lines.append("\n===== "+str(path)+" | "+name+" =====")
    lines.append(s[start:end] if end else "UNBALANCED BRACES")

for name in ["cleanUnusedFiles","delete","releaseThumbnail"]:
    method(main,name)
for name in ["cleanUnusedFiles","delete"]:
    method(cloud,name)

for path in [
    Path("Sources/Engine/ThumbnailService.swift"),
    Path("/mnt/files/mj/كلاود/Sources/Engine/ThumbnailService.swift")
]:
    lines.append("\n===== FULL FILE "+str(path)+" =====")
    lines.append(path.read_text(encoding="utf-8") if path.exists() else "MISSING")

out.parent.mkdir(parents=True,exist_ok=True)
out.write_text("\n".join(lines),encoding="utf-8")
print("REPORT CREATED")
