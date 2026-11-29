from pathlib import Path

s=Path("Sources/App/Store.swift").read_text(encoding="utf-8")
ar=Path("Resources/ar.lproj/Localizable.strings").read_text(encoding="utf-8")
en=Path("Resources/en.lproj/Localizable.strings").read_text(encoding="utf-8")

checks={
"metaBackupURL": "metaBackupURL" in s,
"metaLoadFailed": "private var metaLoadFailed = false" in s,
"backup recovery": "metadata restored from backup" in s,
"corrupt metadata protection": "metadata unreadable; destructive operations blocked" in s,
"persist guard": "guard !metaLoadFailed else" in s,
"backup persistence": "data.write(to: self.metaBackupURL, options: .atomic)" in s,
"cleanup protection": "guard !pendingQueueLoadFailed, !metaLoadFailed else" in s,
"Arabic corrupt message": '"meta.err.corrupt"' in ar,
"Arabic restored message": '"meta.err.restored"' in ar,
"English corrupt message": '"meta.err.corrupt"' in en,
"English restored message": '"meta.err.restored"' in en,
}

backup=list(Path("Backups").glob("*.pre-meta-safety-*"))
checks["metadata safety backups"] = len(backup)>=3

report=["MJ-Wallpaper | META SAFETY PATCH VERIFICATION"]
report += [("PASS" if ok else "MISSING")+" | "+name for name,ok in checks.items()]
report.append("RESULT: "+("PASS" if all(checks.values()) else "INCOMPLETE"))
Path("/mnt/files/mj/نتيجة/181-META-PATCH-VERIFY.txt").write_text(
    "\n".join(report),encoding="utf-8"
)
print("REPORT CREATED")
