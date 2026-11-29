from pathlib import Path
s=Path("Sources/App/Store.swift").read_text(encoding="utf-8")
lines=s.splitlines()
ranges=[(25,115),(183,225),(480,525),(580,616),(1000,1065),(1065,1145)]
out=["MJ-Wallpaper | JOURNAL FINAL CONTEXT"]
for a,b in ranges:
    out.append(f"\n===== LINES {a}-{b} =====")
    out.extend(f"{i}: {lines[i-1]}" for i in range(a,min(b,len(lines))+1))
Path("/mnt/files/mj/نتيجة/187-JOURNAL-FINAL-CONTEXT.txt").write_text(
    "\n".join(out),encoding="utf-8"
)
print("REPORT CREATED")
