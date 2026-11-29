from pathlib import Path
import shutil,time

p=Path("Sources/App/Store.swift")
s=p.read_text(encoding="utf-8")

def replace_one(src,old,new,label):
    n=src.count(old)
    if n!=1:
        raise RuntimeError(label+" mismatch: "+str(n))
    return src.replace(old,new,1)

# Recovery must not infer state from unreadable stores.
s=replace_one(
s,
'''    private func reconcileInterruptedDeliveries() {
        guard let folder = resolveOutputFolder(),''',
'''    private func reconcileInterruptedDeliveries() {
        guard !pendingQueueLoadFailed, !metaLoadFailed else {
            logError("delivery recovery blocked: pending queue or metadata is unreadable")
            return
        }
        guard let folder = resolveOutputFolder(),''',
"recovery trust guard")

# Recovery requires both files and byte-for-byte equality.
s=replace_one(
s,
'''            guard output.pathExtension.lowercased() == "tendies",
                  output.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL,
                  URL(fileURLWithPath: meta.outputPath).standardizedFileURL == output.standardizedFileURL,
                  FileManager.default.fileExists(atPath: output.path),
                  size > 0 else {''',
'''            let staging = pendingFile(item)
            guard output.pathExtension.lowercased() == "tendies",
                  output.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL,
                  URL(fileURLWithPath: meta.outputPath).standardizedFileURL == output.standardizedFileURL,
                  FileManager.default.fileExists(atPath: output.path),
                  FileManager.default.fileExists(atPath: staging.path),
                  size > 0,
                  FileManager.default.contentsEqual(atPath: staging.path, andPath: output.path) else {''',
"recovery content verification")

# Save must not begin when either persistent store is untrusted.
s=replace_one(
s,
'''    func savePending(_ item: PendingWallpaper, name: String, completion: @escaping (DeliveryResult) -> Void) {
        let source = pendingFile(item)''',
'''    func savePending(_ item: PendingWallpaper, name: String, completion: @escaping (DeliveryResult) -> Void) {
        guard !metaLoadFailed, !pendingQueueLoadFailed else {
            let failure = DeliveryResult(shareURL: pendingFile(item), errorKey: "pending.err.persist")
            DispatchQueue.main.async {
                self.notice = Notice(message: Loc.t("meta.err.corrupt"))
                completion(failure)
            }
            return
        }
        let source = pendingFile(item)''',
"save trust guard")

# Verify all modifications before touching disk.
checks={
"recovery trust guard": 'delivery recovery blocked: pending queue or metadata is unreadable' in s,
"staging existence check": 'FileManager.default.fileExists(atPath: staging.path)' in s,
"byte equality check": 'FileManager.default.contentsEqual(atPath: staging.path, andPath: output.path)' in s,
"save trust guard": 'guard !metaLoadFailed, !pendingQueueLoadFailed else' in s,
}
if not all(checks.values()):
    raise RuntimeError("pre-write verification failed")

backup=Path("Backups")
backup.mkdir(exist_ok=True)
stamp=time.strftime("%Y%m%d-%H%M%S")
b=backup/("Store.swift.pre-recovery-safety-"+stamp)
if b.exists():
    raise RuntimeError("backup already exists")
shutil.copy2(p,b)

tmp=p.with_suffix(".swift.tmp")
tmp.write_text(s,encoding="utf-8")
tmp.replace(p)

verify=p.read_text(encoding="utf-8")
post={
"recovery trust guard": 'delivery recovery blocked: pending queue or metadata is unreadable' in verify,
"staging existence check": 'FileManager.default.fileExists(atPath: staging.path)' in verify,
"byte equality check": 'FileManager.default.contentsEqual(atPath: staging.path, andPath: output.path)' in verify,
"save trust guard": 'guard !metaLoadFailed, !pendingQueueLoadFailed else' in verify,
"backup exists": b.is_file() and b.stat().st_size>0
}
report=["MJ-Wallpaper | RECOVERY SAFETY PATCH"]

report += [("PASS" if v else "FAIL")+" | "+k for k,v in post.items()]

report.append("RESULT: "+("PASS" if all(post.values()) else "FAIL"))

Path("/mnt/files/mj/نتيجة/188-RECOVERY-SAFETY.txt").write_text(

    "\n".join(report),encoding="utf-8"

)

if not all(post.values()):

    raise SystemExit("STOP | post-write verification failed")

print("PATCH APPLIED")

print("BACKUP CREATED")

print("REPORT CREATED")

