from pathlib import Path

s=Path("Sources/App/Store.swift").read_text(encoding="utf-8")
names=[
    "func reconcileInterruptedDeliveries(",
    "func savePending(",
    "func deliver(",
    "func savePendingWallpapers("
]
out=["MJ-Wallpaper | DELIVERY AND RECOVERY AUDIT"]

for name in names:
    start=s.find(name)
    if start<0:
        out += ["\n===== MISSING: "+name+" ====="]
        continue
    brace=s.find("{",start)
    if brace<0:
        out += ["\n===== INVALID: "+name+" ====="]
        continue
    depth=0
    end=None
    in_string=False
    escaped=False
    for i in range(brace,len(s)):
        c=s[i]
        if in_string:
            if escaped:
                escaped=False
            elif c=="\\":
                escaped=True
            elif c=='"':
                in_string=False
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
    if end is None:
        out += ["\n===== UNBALANCED: "+name+" ====="]
    else:
        out += ["\n===== "+name+" =====",s[start:end]]

Path("/mnt/files/mj/نتيجة/185-DELIVERY-RECOVERY-AUDIT.txt").write_text(
    "\n".join(out),encoding="utf-8"
)
print("REPORT CREATED")
