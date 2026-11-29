from pathlib import Path
import shutil,time

p=Path("Sources/App/Store.swift")
s=p.read_text(encoding="utf-8")

start=s.find("    func delete(_ u: URL) {")
end=s.find("\n    func ",start+10)
if start<0 or end<0:
    raise SystemExit("STOP | delete function boundaries not found")

old=s[start:end]
if "removeItem(at: u)" not in old or "persistWallpaperMeta()" not in old:
    raise SystemExit("STOP | unexpected delete implementation")

new=r'''    func delete(_ u: URL) {
        ioQueue.async {
            guard u.pathExtension.lowercased() == "tendies",
                  let folder = self.resolveOutputFolder(),
                  u.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else {
                self.logError("external output delete rejected: invalid path")
                return
            }

            guard folder.startAccessingSecurityScopedResource() else {
                DispatchQueue.main.async {
                    self.outputFolderNeedsSelection = true
                    self.notice = Notice(message: Loc.t("deliver.err.save"))
                }
                return
            }
            defer { folder.stopAccessingSecurityScopedResource() }

            let fm = FileManager.default
            guard fm.fileExists(atPath: u.path) else {
                self.logError("external output delete skipped: file missing")
                return
            }

            let key = u.lastPathComponent
            var removedMeta: WallpaperMeta?
            var metadataReady = false

            DispatchQueue.main.sync {
                guard !self.metaLoadFailed else {
                    self.notice = Notice(message: Loc.t("meta.err.corrupt"))
                    return
                }

                if let meta = self.wallpaperMeta[key] {
                    removedMeta = meta
                    self.wallpaperMeta[key] = nil
                    guard self.persistWallpaperMeta() else {
                        self.wallpaperMeta[key] = meta
                        self.notice = Notice(message: Loc.t("pending.err.persist"))
                        return
                    }
                }
                metadataReady = true
            }

            guard metadataReady else {
                self.logError("external output delete blocked: metadata could not be safely updated")
                return
            }

            do {
                try fm.removeItem(at: u)
                guard !fm.fileExists(atPath: u.path) else {
                    throw NSError(domain: "MJWallpaper.Delete", code: 1)
                }
            } catch {
                self.logError("external output delete failed: \(error)")
                if let meta = removedMeta {
                    DispatchQueue.main.sync {
                        self.wallpaperMeta[key] = meta
                        if !self.persistWallpaperMeta() {
                            self.logError("CRITICAL: metadata rollback failed after external delete failure")
                        }
                    }
                }
                DispatchQueue.main.async {
                    self.notice = Notice(message: Loc.t("deliver.err.save"))
                    self.reload()
                }
                return
            }

            DispatchQueue.main.async {
                if let meta = removedMeta {
                    self.releaseThumbnail(meta.thumbnailFilename, excludingMeta: meta.id)
                }
                self.refreshStorageStats()
                self.reload()
            }
        }
    }
'''

backup=Path("Backups")
backup.mkdir(exist_ok=True)
stamp=time.strftime("%Y%m%d-%H%M%S")
b=backup/("Store.swift.pre-delete-safety-"+stamp)
shutil.copy2(p,b)

tmp=p.with_suffix(".swift.tmp")
tmp.write_text(s[:start]+new+s[end:],encoding="utf-8")
tmp.replace(p)

check=p.read_text(encoding="utf-8")
a=check.find("    func delete(_ u: URL) {")
z=check.find("\n    func ",a+10)
part=check[a:z]
tests=[
    ("metadata corruption guard","guard !self.metaLoadFailed" in part),

    ("metadata persisted before deletion",part.find("self.persistWallpaperMeta()") < part.find("fm.removeItem(at: u)")),

    ("rollback on delete failure","metadata rollback failed" in part),

    ("thumbnail release after successful deletion","releaseThumbnail(meta.thumbnailFilename" in part),

    ("backup exists",b.is_file())

]

report=["MJ-Wallpaper | DELETE SAFETY PATCH"]

report += [("PASS" if ok else "FAIL")+" | "+name for name,ok in tests]

report.append("RESULT: "+("PASS" if all(ok for _,ok in tests) else "FAIL"))

Path("/mnt/files/mj/نتيجة/184-DELETE-SAFETY.txt").write_text("\n".join(report),encoding="utf-8")

if not all(ok for _,ok in tests):

    raise SystemExit("STOP | post-patch verification failed")

print("PATCH APPLIED")

print("BACKUP CREATED")

print("REPORT CREATED")

