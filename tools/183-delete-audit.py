from pathlib import Path
s=Path("Sources/App/Store.swift").read_text(encoding="utf-8")
start=s.find("    func delete(")
end=s.find("    func ",start+10)
if start<0 or end<0:
    raise SystemExit("STOP | delete boundaries not found")
report="===== DELETE IMPLEMENTATION =====\n"+s[start:end]
Path("/mnt/files/mj/نتيجة/183-DELETE-AUDIT.txt").write_text(report,encoding="utf-8")
print("REPORT CREATED")
