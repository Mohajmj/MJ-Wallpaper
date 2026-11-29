import Foundation
import SwiftUI

enum Loc {
    static var lang = "system"   // system | ar | en
    static func t(_ key: String) -> String {
        var code = lang
        if code == "system" { code = (Locale.preferredLanguages.first ?? "en").hasPrefix("ar") ? "ar" : "en" }
        if let p = Bundle.main.path(forResource: code, ofType: "lproj"), let b = Bundle(path: p) {
            return b.localizedString(forKey: key, value: key, table: nil)
        }
        return key
    }
}

struct HistoryRecord: Codable, Identifiable {
    var id = UUID()
    var date: String, time: String, video: String, output: String, status: String   // ok | fail | cancelled
    var duration: Double = 0, frames: Int = 0, elapsed: Double = 0
}
struct ReportRecord: Codable, Identifiable {
    var id = UUID()
    var date: String, time: String, video: String, output: String, report: String
}

/// A finished wallpaper kept inside the app container.
struct OutputFile: Identifiable, Equatable {
    var url: URL
    var size: Int64
    var date: Date
    var id: String { url.path }
}


struct PendingWallpaper: Codable, Identifiable {
    var id: String
    var stagingFilename: String
    var videoFilename: String
    var proposedName: String
    var createdAt: Date
    var elapsed: Double
    var outputPath: String
    var videoPath: String
    var videoWidth: Int
    var videoHeight: Int
    var fps: String
    var duration: String
    var frames: Int
    var refs: Int
    var missing: Int
    var zipOK: Bool
    var thumbnailFilename: String?

    var report: BuildReport {
        BuildReport(outputPath: outputPath, videoPath: videoPath,
                    videoWidth: videoWidth, videoHeight: videoHeight,
                    fps: fps, duration: duration, frames: frames,
                    refs: refs, missing: missing, zipOK: zipOK, timings: [])
    }
}

/// Conversion data kept for a wallpaper that was delivered to the external folder.
/// Only real values coming from the finished build are stored; nothing is invented.
struct WallpaperMeta: Codable, Identifiable {
    var id: String
    var outputFilename: String
    var outputPath: String
    var videoName: String
    var createdAt: Date
    var elapsed: Double
    var videoWidth: Int
    var videoHeight: Int
    var fps: String
    var duration: String
    var frames: Int
    var refs: Int
    var missing: Int
    var zipOK: Bool
    var thumbnailFilename: String?
}

/// What the info card shows. Every optional that is nil is simply not displayed.
struct WallpaperDetails {
    var finalName: String
    var size: Int64
    var path: String
    var videoName: String?
    var date: Date?
    var duration: String?        // seconds, as produced by the build
    var elapsed: Double?
    var width: Int?
    var height: Int?
    var fps: String?
    var frames: Int?
    var refs: Int?
    var missing: Int?
    var zipOK: Bool?
}

struct StorageStats: Equatable {
    var videosBytes: Int64 = 0, videosCount = 0
    var pendingBytes: Int64 = 0, pendingCount = 0
    var thumbsBytes: Int64 = 0
    var total: Int64 { videosBytes + pendingBytes + thumbsBytes }
}

struct Notice: Identifiable {
    let id = UUID()
    let message: String
}

struct ImportSummary {
    var imported: [URL] = []
    var failures: [String] = []
}

/// Result of copying a finished wallpaper to the user's chosen folder.
/// `shareURL` is the verified file URL; on success it points to the chosen external folder.
struct DeliveryResult {
    var shareURL: URL
    var finalName: String { shareURL.lastPathComponent }
    var errorKey: String?
    var errorDetail: String?
    var message: String? {
        guard let k = errorKey else { return nil }
        return errorDetail.map { Loc.t(k) + "\n" + $0 } ?? Loc.t(k)
    }
}

enum ImportError: Error, LocalizedError {
    case unsupported(String), emptyFile, invalidVideo, outOfSpace, access(String)
    var errorDescription: String? {
        switch self {
        case .unsupported(let e): return String(format: Loc.t("import.err.unsupported"), e.isEmpty ? "?" : e)
        case .emptyFile: return Loc.t("import.err.empty")
        case .invalidVideo: return Loc.t("import.err.invalid")
        case .outOfSpace: return Loc.t("import.err.space")
        case .access(let d): return String(format: Loc.t("import.err.access"), d)
        }
    }
}

final class AppStore: ObservableObject {
    static let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    let libraryDir: URL
    let outputDir: URL
    let historyURL: URL
    let reportsURL: URL
    let errorsURL: URL
    let thumbsDir: URL
    private let metaURL: URL
    private var metaBackupURL: URL { metaURL.deletingLastPathComponent().appendingPathComponent("MJ-Meta.backup.json") }
    private let ud: UserDefaults
    private static let outputBookmarkKey = "mj.outputFolderBookmark"
    private var pendingURL: URL { libraryDir.deletingLastPathComponent().appendingPathComponent("MJ-Pending.json") }
    private var pendingBackupURL: URL { libraryDir.deletingLastPathComponent().appendingPathComponent("MJ-Pending.backup.json") }
    @Published private(set) var pendingWallpapers: [PendingWallpaper] = []
    /// Prevents overwriting an unreadable queue file with an empty in-memory list.
    private var pendingQueueLoadFailed = false
    private var metaLoadFailed = false
    @Published private(set) var outputFolderName: String?
    @Published private(set) var outputFolderNeedsSelection = true
    /// Conversion data of wallpapers already delivered, keyed by final file name.
    @Published private(set) var wallpaperMeta: [String: WallpaperMeta] = [:]
    @Published private(set) var storageStats = StorageStats()

    // All heavy file work is serialised here, never on the main thread.
    private let ioQueue = DispatchQueue(label: "mj.wallpaper.io", qos: .userInitiated)
    // Small append-only files (history / reports / error log).
    private let metaQueue = DispatchQueue(label: "mj.wallpaper.meta", qos: .utility)
    private var infoCache: [String: (stamp: Date, info: VideoInfo)] = [:]   // ioQueue only

    @Published var videos: [URL] = []
    @Published var infos: [String: VideoInfo] = [:]       // keyed by file path
    @Published var outputs: [OutputFile] = []
    @Published var history: [HistoryRecord] = []
    @Published var reports: [ReportRecord] = []
    @Published var notice: Notice?
    @Published var language: String { didSet { ud.set(language, forKey: "lang"); Loc.lang = language } }
    @Published var appearance: String { didSet { ud.set(appearance, forKey: "appearance") } }

    init(baseDirectory: URL = AppStore.docs, defaults: UserDefaults = .standard) {
        libraryDir = baseDirectory.appendingPathComponent("MJ-Library")
        outputDir = baseDirectory.appendingPathComponent("MJ-Wallpapers")
        historyURL = baseDirectory.appendingPathComponent("MJ-History.jsonl")
        reportsURL = baseDirectory.appendingPathComponent("MJ-Reports.jsonl")
        errorsURL = baseDirectory.appendingPathComponent("MJ-Errors.log")
        thumbsDir = baseDirectory.appendingPathComponent("MJ-Thumbnails")
        metaURL = baseDirectory.appendingPathComponent("MJ-Meta.json")
        ud = defaults
        language = defaults.string(forKey: "lang") ?? "system"
        appearance = defaults.string(forKey: "appearance") ?? "system"
        Loc.lang = language
        refreshOutputFolderState()
        do {
            for d in [libraryDir, outputDir, thumbsDir] {
                try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            }
        } catch {
            notice = Notice(message: Loc.t("storage.err.create") + "\n" + error.localizedDescription)
            logError("storage directory creation failed: \(error)")
        }
        trimErrorLog()
        cleanTemporaryFiles()
        loadWallpaperMeta()
        loadPendingWallpapers()
        reconcileInterruptedDeliveries()
        reload()
        refreshStorageStats()
    }


    func enqueuePending(file: URL, video: URL, report: BuildReport,
                        elapsed: Double, proposedName: String,
                        thumbnailFilename: String? = nil) -> String? {
        let source = file.standardizedFileURL
        guard source.deletingLastPathComponent() == outputDir.standardizedFileURL,
              FileManager.default.fileExists(atPath: source.path),
              ((try? FileManager.default.attributesOfItem(atPath: source.path))?[.size] as? NSNumber)?.intValue ?? 0 > 0 else {
            logError("queue rejected invalid staging file")
            releaseThumbnail(thumbnailFilename)
            return nil
        }
        let item = PendingWallpaper(
            id: UUID().uuidString,
            stagingFilename: file.lastPathComponent,
            videoFilename: video.lastPathComponent,
            proposedName: proposedName,
            createdAt: Date(),
            elapsed: elapsed,
            outputPath: report.outputPath,
            videoPath: report.videoPath,
            videoWidth: report.videoWidth,
            videoHeight: report.videoHeight,
            fps: report.fps,
            duration: report.duration,
            frames: report.frames,
            refs: report.refs,
            missing: report.missing,
            zipOK: report.zipOK,
            thumbnailFilename: thumbnailFilename
        )
        var items = pendingWallpapers
        items.insert(item, at: 0)
        guard savePendingWallpapers(items) else {
            releaseThumbnail(thumbnailFilename)
            return nil
        }
        return item.id
    }

    @discardableResult
    func updatePendingName(_ id: String, name: String) -> Bool {
        var items = pendingWallpapers
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        items[index].proposedName = name
        return savePendingWallpapers(items)
    }

    @discardableResult
    func removePending(_ id: String) -> Bool {
        return savePendingWallpapers(pendingWallpapers.filter { $0.id != id })
    }

    func pendingFile(_ item: PendingWallpaper) -> URL {
        outputDir.appendingPathComponent(item.stagingFilename)
    }

    func pendingVideo(_ item: PendingWallpaper) -> URL {
        libraryDir.appendingPathComponent(item.videoFilename)
    }

    private func loadPendingWallpapers() {
        let fm = FileManager.default

        if !fm.fileExists(atPath: pendingURL.path) {
            guard fm.fileExists(atPath: pendingBackupURL.path) else {
                pendingQueueLoadFailed = false
                pendingWallpapers = []
                return
            }
            do {
                let data = try Data(contentsOf: pendingBackupURL)
                let items = try JSONDecoder().decode([PendingWallpaper].self, from: data)
                try data.write(to: pendingURL, options: .atomic)
                pendingQueueLoadFailed = false
                pendingWallpapers = items
                logError("pending queue restored from backup after primary file was missing")
            } catch {
                pendingQueueLoadFailed = true
                logError("pending backup restore failed: \(error)")
                publish {
                    self.notice = Notice(message: Loc.t("pending.err.persist"))
                }
            }
            return
        }

        do {
            let data = try Data(contentsOf: pendingURL)
            let items = try JSONDecoder().decode([PendingWallpaper].self, from: data)
            pendingQueueLoadFailed = false
            pendingWallpapers = items
            for item in items where !fm.fileExists(atPath: pendingFile(item).path) {
                logError("pending staging file missing; queue entry preserved: \(item.id)")
            }
        } catch {
            let primaryError = error
            do {
                let backupData = try Data(contentsOf: pendingBackupURL)
                let backupItems = try JSONDecoder().decode([PendingWallpaper].self, from: backupData)
                let archiveURL = pendingURL.deletingLastPathComponent()
                    .appendingPathComponent("MJ-Pending.corrupt-\(UUID().uuidString).json")
                let corruptData = try Data(contentsOf: pendingURL)
                try corruptData.write(to: archiveURL, options: .atomic)
                try backupData.write(to: pendingURL, options: .atomic)
                pendingQueueLoadFailed = false
                pendingWallpapers = backupItems
                logError("pending queue restored; corrupt original archived: \(archiveURL.lastPathComponent)")
                for item in backupItems where !fm.fileExists(atPath: pendingFile(item).path) {
                    logError("restored queue staging file missing; entry preserved: \(item.id)")
                }
            } catch {
                pendingQueueLoadFailed = true
                logError("pending queue decode failed: \(primaryError); backup recovery failed: \(error)")
                publish {
                    self.notice = Notice(message: Loc.t("pending.err.persist"))
                }
            }
        }
    }

    @discardableResult
    private func savePendingWallpapers(_ items: [PendingWallpaper]) -> Bool {
        guard !pendingQueueLoadFailed else {
            logError("pending queue write blocked: original queue could not be decoded")
            publish {
                self.notice = Notice(message: Loc.t("pending.err.persist"))
            }
            return false
        }

        do {
            let data = try JSONEncoder().encode(items)
            try data.write(to: pendingURL, options: .atomic)

            do {
                try data.write(to: pendingBackupURL, options: .atomic)
            } catch {
                logError("pending backup refresh failed; primary queue is saved: \(error)")
            }

            publish { self.pendingWallpapers = items }
            return true
        } catch {
            logError("pending queue persistence failed: \(error)")
            publish { self.notice = Notice(message: Loc.t("pending.err.persist")) }
            return false
        }
    }

    private func publish(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    /// Removes a waiting wallpaper only after its queue update is safely persisted.
    func discardPending(_ item: PendingWallpaper) {
        guard let current = pendingWallpapers.first(where: { $0.id == item.id }) else {
            return
        }

        let source = pendingFile(current)
        let originalQueue = pendingWallpapers
        let remaining = originalQueue.filter { $0.id != current.id }

        guard savePendingWallpapers(remaining) else {
            return
        }

        do {
            if FileManager.default.fileExists(atPath: source.path) {
                try FileManager.default.removeItem(at: source)
            }
            guard !FileManager.default.fileExists(atPath: source.path) else {
                throw CocoaError(.fileWriteUnknown)
            }
            releaseThumbnail(current.thumbnailFilename, excludingPending: current.id)
            refreshStorageStats()
        } catch {
            logError("pending discard cleanup failed: \(error)")
            if !savePendingWallpapers(originalQueue) {
                logError("pending discard queue restoration failed: \(current.id)")
            }
            publish {
                self.notice = Notice(message: Loc.t("pending.err.persist"))
            }
        }
    }

    // MARK: saved-wallpaper metadata + thumbnails

    func thumbnailURL(_ filename: String) -> URL { thumbsDir.appendingPathComponent(filename) }

    /// Generates the square thumbnail for a video. Independent of the .tendies pipeline: failure only means "no thumbnail".
    func makeThumbnail(for video: URL, id: String) -> String? {
        let name = id + ".jpg"
        let ok = ThumbnailService.generate(video: video, to: thumbnailURL(name))
        if !ok { logError("thumbnail generation failed for \(video.lastPathComponent)") }
        return ok ? name : nil
    }

    /// Deletes a thumbnail unless another pending item or saved record still uses it.
    private func releaseThumbnail(_ filename: String?, excludingPending: String? = nil, excludingMeta: String? = nil) {
        guard let filename = filename else { return }
        let usedByPending = pendingWallpapers.contains { $0.thumbnailFilename == filename && $0.id != excludingPending }
        let usedByMeta = wallpaperMeta.values.contains { $0.thumbnailFilename == filename && $0.id != excludingMeta }
        guard !usedByPending && !usedByMeta else { return }

        let url = thumbnailURL(filename)
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.removeItem(at: url)
                guard !FileManager.default.fileExists(atPath: url.path) else {
                    logError("thumbnail deletion verification failed: \(filename)")
                    return
                }
            } catch {
                logError("thumbnail deletion failed: \(error)")
                return
            }
        }
        ThumbnailCache.shared.remove(filename)
    }

    private func loadWallpaperMeta() {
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

    /// Reconciles a delivery interrupted after metadata commit but before queue removal.
    private func reconcileInterruptedDeliveries() {
        guard !pendingQueueLoadFailed, !metaLoadFailed else {
            logError("delivery recovery blocked: pending queue or metadata is unreadable")
            return
        }
        guard let folder = resolveOutputFolder(),
              folder.startAccessingSecurityScopedResource() else {
            return
        }
        defer { folder.stopAccessingSecurityScopedResource() }

        var recovered: [(PendingWallpaper, URL)] = []
        for item in pendingWallpapers {
            guard let meta = wallpaperMeta.values.first(where: { $0.id == item.id }) else {
                continue
            }
            let output = folder.appendingPathComponent(meta.outputFilename)
            let size = ((try? FileManager.default.attributesOfItem(atPath: output.path))?[.size] as? NSNumber)?.int64Value ?? 0
            let staging = pendingFile(item)
            guard output.pathExtension.lowercased() == "tendies",
                  output.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL,
                  URL(fileURLWithPath: meta.outputPath).standardizedFileURL == output.standardizedFileURL,
                  FileManager.default.fileExists(atPath: output.path),
                  FileManager.default.fileExists(atPath: staging.path),
                  size > 0,
                  FileManager.default.contentsEqual(atPath: staging.path, andPath: output.path) else {
                continue
            }
            recovered.append((item, output))
        }

        guard !recovered.isEmpty else { return }
        let recoveredIDs = Set(recovered.map { $0.0.id })
        let remaining = pendingWallpapers.filter { !recoveredIDs.contains($0.id) }

        guard savePendingWallpapers(remaining) else {
            logError("delivery recovery deferred: pending queue could not be saved")
            return
        }

        for (item, output) in recovered {
            let staging = pendingFile(item)
            do {
                if FileManager.default.fileExists(atPath: staging.path) {
                    try FileManager.default.removeItem(at: staging)
                }
            } catch {
                logError("recovered staging cleanup failed: \(error)")
            }
            record(video: pendingVideo(item), output: output, ok: true,
                   report: item.report, elapsed: item.elapsed)
            logError("interrupted delivery recovered: \(output.lastPathComponent)")
        }
        refreshStorageStats()
    }

    @discardableResult
    private func persistWallpaperMeta() -> Bool {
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

    private func rollbackDeliveredFile(_ url: URL) {
        guard let folder = resolveOutputFolder(),
              url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL,
              folder.startAccessingSecurityScopedResource() else {
            logError("delivery rollback skipped: output folder access unavailable")
            return
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        } catch {
            logError("delivery rollback failed: \(error)")
        }
    }

    func meta(for output: OutputFile) -> WallpaperMeta? { wallpaperMeta[output.url.lastPathComponent] }

    /// Details shown on the info card. Only real, known values; everything else stays nil and is hidden.
    func details(for output: OutputFile) -> WallpaperDetails {
        var d = WallpaperDetails(finalName: output.url.lastPathComponent, size: output.size, path: output.url.path)
        if let m = meta(for: output) {
            d.videoName = m.videoName; d.date = m.createdAt; d.elapsed = m.elapsed
            d.width = m.videoWidth; d.height = m.videoHeight; d.fps = m.fps; d.duration = m.duration
            d.frames = m.frames; d.refs = m.refs; d.missing = m.missing; d.zipOK = m.zipOK
        } else if let h = history.first(where: { $0.status == "ok" && ($0.output as NSString).lastPathComponent == output.url.lastPathComponent }) {
            // Older wallpapers: only what the history log really recorded.
            d.videoName = h.video
            if h.duration > 0 { d.duration = TendiesBuilder.formatDuration(h.duration) }
            if h.frames > 0 { d.frames = h.frames }
            if h.elapsed > 0 { d.elapsed = h.elapsed }
        }
        if d.date == nil, output.date != .distantPast { d.date = output.date }
        return d
    }

    // MARK: pending -> external delivery (shared by the naming card and the library)

    /// Delivers a waiting wallpaper to the external folder. The queue entry, thumbnail and history are
    /// only touched after the copy has been verified. On failure everything stays so the user can retry.
    func savePending(_ item: PendingWallpaper, name: String, completion: @escaping (DeliveryResult) -> Void) {
        guard !metaLoadFailed, !pendingQueueLoadFailed else {
            let failure = DeliveryResult(shareURL: pendingFile(item), errorKey: "pending.err.persist")
            DispatchQueue.main.async {
                self.notice = Notice(message: Loc.t("meta.err.corrupt"))
                completion(failure)
            }
            return
        }
        let source = pendingFile(item)
        guard updatePendingName(item.id, name: name) else {
            let failure = DeliveryResult(shareURL: source, errorKey: "pending.err.persist")
            DispatchQueue.main.async { completion(failure) }
            return
        }
        let video = pendingVideo(item)
        let fallback = (item.videoFilename as NSString).deletingPathExtension
        DispatchQueue.global(qos: .userInitiated).async {
            let delivery = self.deliver(source, named: name, fallbackName: fallback)
            if let failure = delivery.message {
                self.logError("delivery failed for \(item.videoFilename): \(failure)")
                DispatchQueue.main.async { completion(delivery) }
                return
            }
            DispatchQueue.main.async {
                var report = item.report
                report.outputPath = delivery.shareURL.path
                let m = WallpaperMeta(id: item.id, outputFilename: delivery.finalName, outputPath: delivery.shareURL.path,
                                      videoName: item.videoFilename, createdAt: Date(), elapsed: item.elapsed,
                                      videoWidth: item.videoWidth, videoHeight: item.videoHeight, fps: item.fps,
                                      duration: item.duration, frames: item.frames, refs: item.refs,
                                      missing: item.missing, zipOK: item.zipOK, thumbnailFilename: item.thumbnailFilename)
                let previousMeta = self.wallpaperMeta[m.outputFilename]
                self.wallpaperMeta[m.outputFilename] = m
                guard self.persistWallpaperMeta() else {
                    self.wallpaperMeta[m.outputFilename] = previousMeta
                    self.rollbackDeliveredFile(delivery.shareURL)
                    let failure = DeliveryResult(shareURL: source, errorKey: "pending.err.persist")
                    completion(failure)
                    return
                }

                let remaining = self.pendingWallpapers.filter { $0.id != item.id }
                guard self.savePendingWallpapers(remaining) else {
                    self.wallpaperMeta[m.outputFilename] = previousMeta
                    _ = self.persistWallpaperMeta()
                    self.rollbackDeliveredFile(delivery.shareURL)
                    let failure = DeliveryResult(shareURL: source, errorKey: "pending.err.persist")
                    completion(failure)
                    return
                }

                do {
                    if FileManager.default.fileExists(atPath: source.path) {
                        try FileManager.default.removeItem(at: source)
                    }
                } catch {
                    self.logError("staging cleanup after committed delivery failed: \(error)")
                }
                self.record(video: video, output: delivery.shareURL, ok: true, report: report, elapsed: item.elapsed)
                self.refreshStorageStats()
                completion(delivery)
            }
        }
    }

    /// Final file name the wallpaper would get right now (adds -1, -2 ... when taken). nil if the folder is unavailable.
    func previewUniqueOutputName(_ requested: String, fallback: String) -> String? {
        guard let folder = resolveOutputFolder() else { return nil }
        guard folder.startAccessingSecurityScopedResource() else { return nil }
        defer { folder.stopAccessingSecurityScopedResource() }
        let base = AppStore.cleanName(requested, fallback: fallback)
        return uniqueURL(in: folder, base: base, ext: "tendies").lastPathComponent
    }

    // MARK: storage management

    func refreshStorageStats() {
        ioQueue.async {
            func size(_ u: URL) -> Int64 {
                Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
            var st = StorageStats()
            for u in self.list(self.libraryDir) { st.videosBytes += size(u); st.videosCount += 1 }
            for u in self.list(self.thumbsDir) { st.thumbsBytes += size(u) }
            for u in self.list(self.outputDir) { st.pendingBytes += size(u); st.pendingCount += 1 }
            DispatchQueue.main.async { self.storageStats = st }
        }
    }

    /// Removes only what the app no longer needs: imported videos and staging files that no waiting item uses,
    /// and orphaned thumbnails. Never touches wallpapers saved in the external folder.
    /// Callers must not run this while a conversion is running or being named.
    func cleanUnusedFiles(completion: (() -> Void)? = nil) {
        guard !pendingQueueLoadFailed, !metaLoadFailed else {
            logError("cleanup blocked: pending queue or wallpaper metadata could not be decoded")
            DispatchQueue.main.async {
                self.notice = Notice(message: Loc.t("pending.err.persist"))
                completion?()
            }
            return
        }

        let pending = pendingWallpapers
        let metas = Array(wallpaperMeta.values)
        ioQueue.async {
            let fm = FileManager.default
            let keepVideos = Set(pending.map { $0.videoFilename })
            let keepStaging = Set(pending.map { $0.stagingFilename })
            let keepThumbs = Set(pending.compactMap { $0.thumbnailFilename } + metas.compactMap { $0.thumbnailFilename })
            for u in self.list(self.libraryDir) where !keepVideos.contains(u.lastPathComponent) { try? fm.removeItem(at: u) }
            for u in self.list(self.outputDir) where !keepStaging.contains(u.lastPathComponent) { try? fm.removeItem(at: u) }
            for u in self.list(self.thumbsDir) where !keepThumbs.contains(u.lastPathComponent) {
                try? fm.removeItem(at: u); ThumbnailCache.shared.remove(u.lastPathComponent)
            }
            self.logError("cleanup of unused internal files finished")
            self.reload()
            self.refreshStorageStats()
            DispatchQueue.main.async { completion?() }
        }
    }

    private func resolveOutputFolder() -> URL? {
        guard let data = ud.data(forKey: Self.outputBookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let renewed = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            ud.set(renewed, forKey: Self.outputBookmarkKey)
        }
        return url
    }

    /// Resolved external folder, so the share sheet can keep security-scoped access open while sharing.
    func outputFolderForAccess() -> URL? { resolveOutputFolder() }

    private func refreshOutputFolderState() {
        let folder = resolveOutputFolder()
        outputFolderName = folder?.lastPathComponent
        outputFolderNeedsSelection = folder == nil
    }

    func setOutputFolder(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard access else {
            notice = Notice(message: Loc.t("deliver.err.save") + "\n" + Loc.t("settings.output.noaccess"))
            return
        }
        do {
            let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            let probe = url.appendingPathComponent(".mj-wallpaper-access-test")
            try Data("MJ".utf8).write(to: probe, options: .atomic)
            try FileManager.default.removeItem(at: probe)
            ud.set(bookmark, forKey: Self.outputBookmarkKey)
            outputFolderName = url.lastPathComponent
            outputFolderNeedsSelection = false
            logError("output folder selected: \(url.lastPathComponent)")
            reload()
        } catch {
            logError("output folder selection failed: \(error)")
            notice = Notice(message: Loc.t("deliver.err.save") + "\n" + error.localizedDescription)
        }
    }

    var colorScheme: ColorScheme? {
        switch appearance {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }
    var isArabic: Bool { language == "ar" || (language == "system" && (Locale.preferredLanguages.first ?? "").hasPrefix("ar")) }

    // MARK: library

    /// Re-reads library, outputs, history and reports off the main thread, then publishes on main.
    func reload(completion: (() -> Void)? = nil) {
        ioQueue.async {
            let exts = VideoProbe.supportedExtensions + VideoProbe.legacyExtensions
            let vids = self.list(self.libraryDir).filter { exts.contains($0.pathExtension.lowercased()) }
            var infos: [String: VideoInfo] = [:]
            var cache: [String: (stamp: Date, info: VideoInfo)] = [:]
            for v in vids where VideoProbe.isSupported(v) {
                let stamp = ((try? v.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate) ?? .distantPast
                if let c = self.infoCache[v.path], c.stamp == stamp { infos[v.path] = c.info; cache[v.path] = c; continue }
                if let i = try? VideoProbe.info(url: v) { infos[v.path] = i; cache[v.path] = (stamp, i) }
            }
            self.infoCache = cache
            let folder = self.resolveOutputFolder()
            var folderUnavailable = folder == nil
            var outs: [OutputFile] = []
            if let folder = folder {
                let access = folder.startAccessingSecurityScopedResource()
                if access {
                    outs = self.list(folder)
                        .filter { $0.pathExtension.lowercased() == "tendies" }
                        .map { (u: URL) -> OutputFile in
                            let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                            return OutputFile(url: u, size: Int64(v?.fileSize ?? 0), date: v?.contentModificationDate ?? .distantPast)
                        }
                        .sorted { $0.date > $1.date }
                    folder.stopAccessingSecurityScopedResource()
                } else {
                    folderUnavailable = true
                }
            }
            let hist = Array(self.readJSONL(self.historyURL, HistoryRecord.self).reversed())
            let reps = Array(self.readJSONL(self.reportsURL, ReportRecord.self).reversed())
            DispatchQueue.main.async {
                self.videos = vids; self.infos = infos; self.outputs = outs
                self.outputFolderNeedsSelection = folderUnavailable
                self.outputFolderName = folderUnavailable ? nil : folder?.lastPathComponent
                self.history = hist; self.reports = reps
                completion?()
            }
        }
    }

    private func list(_ d: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [])
            .filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Imports one or more videos into the app library. Never touches the originals unless `removeSources`
    /// is set, which is only used for private temp copies created by the Photos picker.
    /// Success means a verified, playable copy exists inside the library.
    func importVideos(_ urls: [URL], removeSources: Bool = false, completion: ((ImportSummary) -> Void)? = nil) {
        ioQueue.async {
            var summary = ImportSummary()
            for u in urls {
                do {
                    let dst = try self.importOne(u, removeSource: removeSources)
                    summary.imported.append(dst)
                    self.logError("import: success \(dst.lastPathComponent)")
                } catch {
                    let msg = "\(u.lastPathComponent): \(error.localizedDescription)"
                    summary.failures.append(msg)
                    self.logError("import failed: \(msg)")
                }
            }
            let done = summary
            self.reload {
                if !done.failures.isEmpty { self.notice = Notice(message: done.failures.joined(separator: "\n")) }
                completion?(done)
            }
        }
    }

    /// Convenience kept for API compatibility with the old signature.
    func importFile(_ src: URL, into dir: URL) { importVideos([src]) }

    private func importOne(_ src: URL, removeSource: Bool) throws -> URL {
        let fm = FileManager.default
        let access = src.startAccessingSecurityScopedResource()
        defer {
            if access { src.stopAccessingSecurityScopedResource() }
            if removeSource { removeTemporarySource(src) }
        }
        logError("import: \(src.lastPathComponent) security scope access=\(access)")
        let ext = src.pathExtension.lowercased()
        guard VideoProbe.supportedExtensions.contains(ext) else { throw ImportError.unsupported(ext) }

        // Copy to a hidden staging file first: the library never lists a half-copied video.
        let staging = libraryDir.appendingPathComponent(".import-\(UUID().uuidString).\(ext)")
        defer { try? fm.removeItem(at: staging) }
        var coordError: NSError?
        var copyError: Error?
        // Coordinated read also triggers the download of iCloud Drive / provider placeholders.
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: src, options: [], error: &coordError) { readURL in
            do { try fm.copyItem(at: readURL, to: staging) } catch { copyError = error }
        }
        let readFailure: Error? = coordError.map { $0 as Error } ?? copyError
        if let e = readFailure { throw AppStore.mapIOError(e) }

        let attrs = try? fm.attributesOfItem(atPath: staging.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { throw ImportError.emptyFile }
        do { _ = try VideoProbe.info(url: staging) } catch { throw ImportError.invalidVideo }

        let dst = uniqueURL(in: libraryDir, base: AppStore.cleanName(src.deletingPathExtension().lastPathComponent, fallback: "Video"), ext: ext)
        do { try fm.moveItem(at: staging, to: dst) } catch { throw AppStore.mapIOError(error) }
        return dst
    }

    private func removeTemporarySource(_ src: URL) {
        let parent = src.deletingLastPathComponent()
        if parent.lastPathComponent.hasPrefix("mj-import-") { try? FileManager.default.removeItem(at: parent) }
    }

    static func mapIOError(_ error: Error) -> ImportError {
        let ns = error as NSError
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace || (ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC)) {
            return .outOfSpace
        }
        return .access(ns.localizedDescription)
    }

    func delete(_ u: URL) {
        ioQueue.async {
            guard u.pathExtension.lowercased() == "tendies" else {
                self.logError("external output delete rejected: invalid extension")
                DispatchQueue.main.async {
                    self.notice = Notice(message: Loc.t("deliver.err.save"))
                }
                return
            }

            guard let folder = self.resolveOutputFolder() else {
                self.logError("external output delete rejected: output folder unavailable")
                DispatchQueue.main.async {
                    self.outputFolderNeedsSelection = true
                    self.notice = Notice(message: Loc.t("deliver.err.save"))
                }
                return
            }

            guard u.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else {
                self.logError("external output delete rejected: path is outside selected folder")
                DispatchQueue.main.async {
                    self.notice = Notice(message: Loc.t("deliver.err.save"))
                }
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
                self.logError("external output delete skipped: file missing at \(u.path)")
                DispatchQueue.main.async {
                    self.notice = Notice(message: Loc.t("deliver.err.save"))
                    self.reload()
                }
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
                // File Provider locations require coordinated deletion.
                var coordinationError: NSError?
                var removalError: Error?

                NSFileCoordinator(filePresenter: nil).coordinate(
                    writingItemAt: u,
                    options: .forDeleting,
                    error: &coordinationError
                ) { coordinatedURL in
                    do {
                        try fm.removeItem(at: coordinatedURL)
                    } catch {
                        removalError = error
                    }
                }

                if let error = coordinationError {
                    throw error
                }
                if let error = removalError {
                    throw error
                }

                guard !fm.fileExists(atPath: u.path) else {
                    throw NSError(
                        domain: "MJWallpaper.Delete",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "File still exists after coordinated deletion"]
                    )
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

    func deleteOutput(_ f: OutputFile) { delete(f.url) }

    func templateURL() -> URL? { Bundle.main.url(forResource: "Video-B-anim", withExtension: "tendies") }

    // MARK: external output delivery

    func deliver(_ file: URL, named requestedName: String, fallbackName: String) -> DeliveryResult {
        func failure(_ detail: String) -> DeliveryResult {
            DeliveryResult(shareURL: file, errorKey: "deliver.err.save", errorDetail: detail)
        }

        guard file.deletingLastPathComponent().standardizedFileURL == outputDir.standardizedFileURL else {
            logError("deliver rejected unexpected staging path")
            return failure("unexpected staging location")
        }
        let sourceSize = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
        guard FileManager.default.fileExists(atPath: file.path), sourceSize > 0 else {
            logError("deliver source missing or empty: \(file.path)")
            return failure("staging file missing or empty")
        }
        guard let folder = resolveOutputFolder() else {
            DispatchQueue.main.async { self.outputFolderNeedsSelection = true }
            return failure("No accessible output folder is selected")
        }
        let access = folder.startAccessingSecurityScopedResource()
        guard access else {
            DispatchQueue.main.async { self.outputFolderNeedsSelection = true }
            return failure("Output folder permission is unavailable")
        }
        defer { folder.stopAccessingSecurityScopedResource() }

        let base = AppStore.cleanName(requestedName, fallback: fallbackName)
        // The name is re-checked at save time: files may have changed while the card was open.
        var destination = uniqueURL(in: folder, base: base, ext: "tendies")
        var failureError: Error?
        for _ in 0..<4 {
            destination = uniqueURL(in: folder, base: base, ext: "tendies")
            var coordinationError: NSError?
            var copyError: Error?
            var cleanupError: Error?
            NSFileCoordinator(filePresenter: nil).coordinate(
                readingItemAt: file, options: [],
                writingItemAt: destination, options: [],
                error: &coordinationError
            ) { sourceURL, destinationURL in
                do {
                    try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                } catch {
                    copyError = error
                    let nsError = error as NSError
                    let isNameCollision =
                        (error as? CocoaError)?.code == .fileWriteFileExists ||
                        nsError.code == NSFileWriteFileExistsError

                    if !isNameCollision &&
                       FileManager.default.fileExists(atPath: destinationURL.path) {
                        do {
                            try FileManager.default.removeItem(at: destinationURL)
                        } catch {
                            cleanupError = error
                        }
                    }
                }
            }
            if let cleanupError = cleanupError {
                logError("partial delivery cleanup failed: \(cleanupError)")
            }
            failureError = coordinationError ?? copyError
            if let e = failureError, (e as? CocoaError)?.code == .fileWriteFileExists || (e as NSError).code == NSFileWriteFileExistsError {
                continue            // someone took the name just now: pick the next free one
            }
            break
        }
        if let error = failureError {
            logError("external delivery copy failed: \(error)")
            return failure(error.localizedDescription)
        }

        let destinationSize = ((try? FileManager.default.attributesOfItem(atPath: destination.path))?[.size] as? NSNumber)?.int64Value ?? 0
        guard FileManager.default.fileExists(atPath: destination.path), destinationSize == sourceSize, destinationSize > 0 else {
            try? FileManager.default.removeItem(at: destination)
            logError("external delivery verification failed: \(destination.path)")
            return failure("External file verification failed")
        }
        logError("external delivery verified and retained for transaction: \(destination.lastPathComponent), \(destinationSize) bytes")
        return DeliveryResult(shareURL: destination)
    }

    // MARK: naming

    static func cleanName(_ name: String, fallback: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        var clean = name.components(separatedBy: bad).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        while clean.hasPrefix(".") { clean.removeFirst() }
        if clean.count > 80 { clean = String(clean.prefix(80)) }
        return clean.isEmpty ? fallback : clean
    }

    private func uniqueURL(in dir: URL, base: String, ext: String) -> URL {
        func make(_ n: Int) -> URL {
            let name = n == 0 ? base : "\(base)-\(n)"
            return dir.appendingPathComponent(ext.isEmpty ? name : name + "." + ext)
        }
        var n = 0
        while FileManager.default.fileExists(atPath: make(n).path) { n += 1 }
        return make(n)
    }

    func uniqueOutput(_ name: String) -> URL {
        uniqueURL(in: outputDir, base: AppStore.cleanName(name, fallback: "MJ-Wallpaper"), ext: "tendies")
    }

    private func cleanTemporaryFiles() {
        ioQueue.async {
            let tmp = FileManager.default.temporaryDirectory
            for u in (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)) ?? []
            where u.lastPathComponent.hasPrefix("mj-import-") || u.lastPathComponent.hasPrefix("wallpaper-") {
                try? FileManager.default.removeItem(at: u)
            }
            for u in (try? FileManager.default.contentsOfDirectory(at: self.libraryDir, includingPropertiesForKeys: nil)) ?? []
            where u.lastPathComponent.hasPrefix(".import-") {
                try? FileManager.default.removeItem(at: u)
            }
        }
    }

    // MARK: history / reports / errors

    private func stamp() -> (String, String) {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"; let d = f.string(from: Date()); f.dateFormat = "HH:mm:ss"; return (d, f.string(from: Date()))
    }

    func record(video: URL, output: URL, ok: Bool, report: BuildReport?, elapsed: Double, cancelled: Bool = false) {
        let (d, t) = stamp()
        append(HistoryRecord(date: d, time: t, video: video.lastPathComponent, output: output.path,
                             status: ok ? "ok" : (cancelled ? "cancelled" : "fail"),
                             duration: Double(report?.duration ?? "0") ?? 0, frames: report?.frames ?? 0, elapsed: elapsed), to: historyURL)
        if let r = report { append(ReportRecord(date: d, time: t, video: video.lastPathComponent, output: output.path, report: r.text), to: reportsURL) }
        reload()
    }

    func logError(_ s: String) {
        let (d, t) = stamp()
        let line = Data("[\(d) \(t)] \(s)\n".utf8)
        metaQueue.async { AppStore.appendData(line, to: self.errorsURL) }
    }

    func clear(_ u: URL) {
        metaQueue.sync { try? Data().write(to: u) }
        reload()
    }

    private func append<T: Encodable>(_ v: T, to u: URL) {
        guard var data = try? JSONEncoder().encode(v) else { return }
        data.append(0x0A)
        metaQueue.async { AppStore.appendData(data, to: u) }
    }

    /// Append that can never raise an Objective-C exception (full disk, deleted file ...).
    private static func appendData(_ data: Data, to u: URL) {
        if !FileManager.default.fileExists(atPath: u.path) { _ = FileManager.default.createFile(atPath: u.path, contents: nil) }
        guard let h = try? FileHandle(forWritingTo: u) else { return }
        do { try h.seekToEnd(); try h.write(contentsOf: data); try h.close() } catch { try? h.close() }
    }

    private func readJSONL<T: Decodable>(_ u: URL, _ t: T.Type) -> [T] {
        metaQueue.sync { () -> [T] in
            guard let s = try? String(contentsOf: u, encoding: .utf8) else { return [] }
            return s.split(separator: "\n").compactMap { try? JSONDecoder().decode(T.self, from: Data($0.utf8)) }
        }
    }

    private func trimErrorLog() {
        metaQueue.async {
            guard let d = try? Data(contentsOf: self.errorsURL), d.count > 512 * 1024 else { return }
            try? d.suffix(256 * 1024).write(to: self.errorsURL)
        }
    }
}
