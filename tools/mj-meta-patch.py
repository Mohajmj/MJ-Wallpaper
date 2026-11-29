from pathlib import Path
import shutil,time

p=Path("Sources/App/Store.swift")
ar=Path("Resources/ar.lproj/Localizable.strings")
en=Path("Resources/en.lproj/Localizable.strings")
s=p.read_text(encoding="utf-8")
a=ar.read_text(encoding="utf-8")
e=en.read_text(encoding="utf-8")

def once(src,old,new,label):
    n=src.count(old)
    if n!=1:
        raise RuntimeError(label+" mismatch: "+str(n))
    return src.replace(old,new,1)

s=once(s,'    private let metaURL: URL\n',
'''    private let metaURL: URL
    private var metaBackupURL: URL { metaURL.deletingLastPathComponent().appendingPathComponent("MJ-Meta.backup.json") }
''',"metaURL")

s=once(s,'    private var pendingQueueLoadFailed = false\n',
'''    private var pendingQueueLoadFailed = false
    private var metaLoadFailed = false
''',"metadata flag")

start=s.find('    private func loadWallpaperMeta() {')
end=s.find('    /// Reconciles a delivery interrupted',start)
if start<0 or end<0:
    raise RuntimeError("loader boundaries not found")

loader=r'''    private func loadWallpaperMeta() {
        let fm = FileManager.default
        let primaryExists = fm.fileExists(atPath: metaURL.path)
        let backupExists = fm.fileExists(atPath: metaBackupURL.path)

        guard primaryExists || backupExists else {
            wallpaperMeta = [:]
            metaLoadFailed = false
            return
        }

        func decode(_ url: URL) -> (Data, [WallpaperMeta])? {
            guard let data = try? Data(contentsOf: url),
                  let list = try? JSONDecoder().decode([WallpaperMeta].self, from: data) else { return nil }
            return (data, list)
        }

        if let primary = decode(metaURL) {
            var map: [String: WallpaperMeta] = [:]
            for item in primary.1 { map[item.outputFilename] = item }
            wallpaperMeta = map
            metaLoadFailed = false
            do { try primary.0.write(to: metaBackupURL, options: .atomic) }
            catch { logError("metadata backup refresh failed: \(error)") }
            return
        }

        if let backup = decode(metaBackupURL) {
            if primaryExists {
                let archive = metaURL.deletingLastPathComponent()
                    .appendingPathComponent("MJ-Meta.corrupt-\(UUID().uuidString).json")
                do { try fm.copyItem(at: metaURL, to: archive) }
                catch { logError("corrupt metadata archive failed: \(error)") }
            }
            do {
                try backup.0.write(to: metaURL, options: .atomic)
                var map: [String: WallpaperMeta] = [:]
                for item in backup.1 { map[item.outputFilename] = item }
                wallpaperMeta = map
                metaLoadFailed = false
                logError("metadata restored from backup")
                publish { self.notice = Notice(message: Loc.t("meta.err.restored")) }
            } catch {
                wallpaperMeta = [:]
                metaLoadFailed = true
                logError("metadata backup restore failed: \(error)")
                publish { self.notice = Notice(message: Loc.t("meta.err.corrupt")) }
            }
            return
        }

        if primaryExists {
            let archive = metaURL.deletingLastPathComponent()
                .appendingPathComponent("MJ-Meta.corrupt-\(UUID().uuidString).json")
            do { try fm.copyItem(at: metaURL, to: archive) }
            catch { logError("corrupt metadata archive failed: \(error)") }
        }
        wallpaperMeta = [:]
        metaLoadFailed = true
        logError("metadata unreadable; destructive operations blocked")
        publish { self.notice = Notice(message: Loc.t("meta.err.corrupt")) }
    }

'''
s=s[:start]+loader+s[end:]

start=s.find('    private func persistWallpaperMeta() -> Bool {')
end=s.find('    private func rollbackDeliveredFile',start)
if start<0 or end<0:
    raise RuntimeError("persistence boundaries not found")

persist=r'''    private func persistWallpaperMeta() -> Bool {
         guard !metaLoadFailed else {

            logError("metadata write blocked because existing metadata could not be recovered")

            return false

        }

        let list = Array(wallpaperMeta.values)

        guard let data = try? JSONEncoder().encode(list) else { return false }

        do {

            try metaQueue.sync {

                try data.write(to: self.metaURL, options: .atomic)

            }

        } catch {

            logError("wallpaper metadata persistence failed: \(error)")

            publish { self.notice = Notice(message: Loc.t("pending.err.persist")) }

            return false

        }

        do {

            try metaQueue.sync {

                try data.write(to: self.metaBackupURL, options: .atomic)

            }

        } catch {

            logError("metadata backup write failed: \(error)")

        }

        return true

    }

'''

s=s[:start]+persist+s[end:]

start=s.find('    func cleanUnusedFiles(')

end=s.find('        let pending = pendingWallpapers',start)

if start<0 or end<0:

    raise RuntimeError("cleanup boundaries not found")

chunk=s[start:end]

old='guard !pendingQueueLoadFailed else {'

if chunk.count(old)!=1:

    raise RuntimeError("cleanup guard mismatch: "+str(chunk.count(old)))

chunk=chunk.replace(old,'guard !pendingQueueLoadFailed, !metaLoadFailed else {',1)

chunk=chunk.replace(

'cleanup blocked: pending queue could not be decoded',

'cleanup blocked: pending queue or wallpaper metadata could not be decoded',1)

s=s[:start]+chunk+s[end:]

a=once(a,

'    "pending.err.persist" = "تعذّر حفظ قائمة الخلفيات المنتظرة."; ',

'    "pending.err.persist" = "تعذّر حفظ قائمة الخلفيات المنتظرة.";\n    "meta.err.corrupt" = "تعذّرت قراءة بيانات الخلفيات. تم إيقاف التعديلات والحذف لحماية ملفاتك.";\n    "meta.err.restored" = "تمت استعادة بيانات الخلفيات من النسخة الاحتياطية.";',

'Arabic localization') if '    "pending.err.persist" = "تعذّر حفظ قائمة الخلفيات المنتظرة."; ' in a else once(

a,'"pending.err.persist" = "تعذّر حفظ قائمة الخلفيات المنتظرة.";','    "pending.err.persist" = "تعذّر حفظ قائمة الخلفيات المنتظرة.";\n    "meta.err.corrupt" = "تعذّرت قراءة بيانات الخلفيات. تم إيقاف التعديلات والحذف لحماية ملفاتك.";\n    "meta.err.restored" = "تمت استعادة بيانات الخلفيات من النسخة الاحتياطية.";',

'Arabic localization')

e=once(e,

'    "pending.err.persist" = "Could not save the waiting-wallpapers list."; ',

'    "pending.err.persist" = "Could not save the waiting-wallpapers list.";\n    "meta.err.corrupt" = "Wallpaper data could not be read. Editing and deletion are blocked to protect your files.";\n    "meta.err.restored" = "Wallpaper data was restored from its backup.";',

'English localization') if '    "pending.err.persist" = "Could not save the waiting-wallpapers list."; ' in e else once(

e,'"pending.err.persist" = "Could not save the waiting-wallpapers list.";','    "pending.err.persist" = "Could not save the waiting-wallpapers list.";\n    "meta.err.corrupt" = "Wallpaper data could not be read. Editing and deletion are blocked to protect your files.";\n    "meta.err.restored" = "Wallpaper data was restored from its backup.";',

'English localization')

backup=Path("Backups")

backup.mkdir(exist_ok=True)

stamp=time.strftime("%Y%m%d-%H%M%S")

for f in (p,ar,en):

    shutil.copy2(f,backup/(f.name+".pre-meta-safety-"+stamp))

for f,content in ((p,s),(ar,a),(en,e)):

    tmp=f.with_suffix(f.suffix+".tmp")

    tmp.write_text(content,encoding="utf-8")

    tmp.replace(f)

print("PATCH APPLIED")

print("BACKUPS CREATED")

