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

final class AppStore: ObservableObject {
    static let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    let libraryDir: URL
    let outputDir: URL
    let historyURL: URL
    let reportsURL: URL
    let errorsURL: URL
    let thumbsDir: URL
    private let metaURL: URL
    private let deletionJournalURL: URL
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
    let fileOperationCoordinator = FileOperationCoordinator()
    private let pendingMutationLock = NSRecursiveLock()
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
        deletionJournalURL = baseDirectory.appendingPathComponent("MJ-Deletion-Journal.json")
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
        recoverInterruptedDeletion()
        reconcileInterruptedDeliveries()
        reload()
        refreshStorageStats()
    }


    func enqueuePending(file: URL, video: URL, report: BuildReport,
                        elapsed: Double, proposedName: String,
                        thumbnailFilename: String? = nil) -> String? {
        pendingMutationLock.lock()
        defer { pendingMutationLock.unlock() }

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
        pendingMutationLock.lock()
        defer { pendingMutationLock.unlock() }

        var items = pendingWallpapers
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        items[index].proposedName = name
        return savePendingWallpapers(items)
    }

    @discardableResult
    func removePending(_ id: String) -> Bool {
        guard let mutation = fileOperationCoordinator.beginPendingMutation(id: id) else {
            return false
        }
        defer { mutation.finish() }

        pendingMutationLock.lock()
        defer { pendingMutationLock.unlock() }

        return savePendingWallpapers(pendingWallpapers.filter { $0.id != id })
    }

    private func validatedPendingFile(_ item: PendingWallpaper) -> URL? {
        guard isSafeBasename(item.stagingFilename, extensions: ["tendies"]) else {
            return nil
        }
        return validatedPendingChild(item.stagingFilename, in: outputDir)
    }

    private func validatedPendingVideo(_ item: PendingWallpaper) -> URL? {
        guard isSafeBasename(item.videoFilename, extensions: allowedVideoExtensions) else {
            return nil
        }
        return validatedPendingChild(item.videoFilename, in: libraryDir)
    }

    // Compatibility wrappers for non-destructive UI callers.
    func pendingFile(_ item: PendingWallpaper) -> URL {
        validatedPendingFile(item) ?? outputDir.appendingPathComponent(".blocked-" + UUID().uuidString)
    }

    func pendingVideo(_ item: PendingWallpaper) -> URL {
        validatedPendingVideo(item) ?? libraryDir.appendingPathComponent(".blocked-" + UUID().uuidString)
    }

    private func validatedPendingChild(_ filename: String, in directory: URL) -> URL? {
        let fm = FileManager.default

        guard (try? fm.destinationOfSymbolicLink(atPath: directory.path)) == nil,
              let dirValues = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              dirValues.isDirectory == true,
              dirValues.isSymbolicLink != true else {
            return nil
        }

        let candidate = directory.appendingPathComponent(filename, isDirectory: false)

        // Reject symbolic links, including dangling links.
        guard (try? fm.destinationOfSymbolicLink(atPath: candidate.path)) == nil else {
            return nil
        }

        if fm.fileExists(atPath: candidate.path) {
            guard let attributes = try? fm.attributesOfItem(atPath: candidate.path),
                  (attributes[.type] as? FileAttributeType) == .typeRegular else {
                return nil
            }
        }

        return candidate
    }

    // MARK: - Filename validation

    private func isSafeIdentifier(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 128 else { return false }
        return value.unicodeScalars.allSatisfy {
            !CharacterSet.controlCharacters.contains($0)
        } && !value.contains("/") && !value.contains("\\")
    }

    private func isSafeBasename(_ name: String, extensions: Set<String>) -> Bool {
        guard !name.isEmpty,
              name != ".", name != "..",
              name == URL(fileURLWithPath: name).lastPathComponent,
              !name.contains("/"), !name.contains("\\"),
              name.unicodeScalars.allSatisfy({
                  !CharacterSet.controlCharacters.contains($0)
              }) else { return false }

        return extensions.contains(URL(fileURLWithPath: name).pathExtension.lowercased())
    }

    private var allowedVideoExtensions: Set<String> {
        Set(VideoProbe.supportedExtensions + VideoProbe.legacyExtensions)
    }

    private func isValidPendingRecord(_ item: PendingWallpaper) -> Bool {
        guard isSafeIdentifier(item.id),
              isSafeBasename(item.stagingFilename, extensions: ["tendies"]),
              isSafeBasename(item.videoFilename, extensions: allowedVideoExtensions) else {
            return false
        }

        if let thumbnail = item.thumbnailFilename {
            guard isSafeBasename(thumbnail, extensions: ["jpg"]) else { return false }
        }
        return true
    }

    private func isValidPendingRecords(_ items: [PendingWallpaper]) -> Bool {
        var ids = Set<String>()
        var stagingNames = Set<String>()

        for item in items {
            guard isValidPendingRecord(item),
                  ids.insert(item.id).inserted,
                  stagingNames.insert(item.stagingFilename).inserted else {
                return false
            }
        }
        return true
    }

    private func isValidMetadataRecord(_ item: WallpaperMeta) -> Bool {
        guard isSafeIdentifier(item.id),
              isSafeBasename(item.outputFilename, extensions: ["tendies"]),
              isSafeBasename(item.videoName, extensions: allowedVideoExtensions),
              item.outputPath.hasPrefix("/"),
              URL(fileURLWithPath: item.outputPath).lastPathComponent == item.outputFilename else {
            return false
        }

        if let thumbnail = item.thumbnailFilename {
            guard isSafeBasename(thumbnail, extensions: ["jpg"]) else { return false }
        }
        return true
    }

    private func isValidMetadataRecords(_ items: [WallpaperMeta]) -> Bool {
        var ids = Set<String>()
        var outputNames = Set<String>()

        for item in items {
            guard isValidMetadataRecord(item),
                  ids.insert(item.id).inserted,
                  outputNames.insert(item.outputFilename).inserted else {
                return false
            }
        }
        return true
    }

        private func loadPendingWallpapers() {
        let fm = FileManager.default

        func failClosed(_ reason: String) {
            pendingQueueLoadFailed = true
            pendingWallpapers = []
            logError("pending queue blocked; files preserved: \(reason)")
            publish {
                self.notice = Notice(message: Loc.t("pending.err.persist"))
            }
        }

        func decode(_ url: URL) throws -> (Data, [PendingWallpaper]) {
            let data = try Data(contentsOf: url)
            let items = try JSONDecoder().decode([PendingWallpaper].self, from: data)
            return (data, items)
        }

        if !fm.fileExists(atPath: pendingURL.path) {
            guard fm.fileExists(atPath: pendingBackupURL.path) else {
                pendingQueueLoadFailed = false
                pendingWallpapers = []
                return
            }
            do {
                let backup = try decode(pendingBackupURL)
                guard isValidPendingRecords(backup.1) else {
                    failClosed("backup contains invalid records")
                    return
                }
                try backup.0.write(to: pendingURL, options: .atomic)
                pendingQueueLoadFailed = false
                pendingWallpapers = backup.1
                logError("pending queue restored from validated backup")
            } catch {
                failClosed("backup restore failed: \(error)")
            }
            return
        }

        let primary: (Data, [PendingWallpaper])
        do {
            primary = try decode(pendingURL)
        } catch {
            let primaryError = error
            do {
                let backup = try decode(pendingBackupURL)
                guard isValidPendingRecords(backup.1) else {
                    failClosed("backup contains invalid records")
                    return
                }
                let archiveURL = pendingURL.deletingLastPathComponent()
                    .appendingPathComponent("MJ-Pending.corrupt-\(UUID().uuidString).json")
                let corruptData = try Data(contentsOf: pendingURL)
                try corruptData.write(to: archiveURL, options: .atomic)
                try backup.0.write(to: pendingURL, options: .atomic)
                pendingQueueLoadFailed = false
                pendingWallpapers = backup.1
                logError("pending queue restored; corrupt original archived: \(archiveURL.lastPathComponent)")
            } catch {
                failClosed("primary decode failed: \(primaryError); backup recovery failed: \(error)")
            }
            return
        }

        guard isValidPendingRecords(primary.1) else {
            failClosed("primary contains invalid records")
            return
        }

        pendingQueueLoadFailed = false
        pendingWallpapers = primary.1

        for item in primary.1 {
            guard let staging = validatedPendingFile(item) else {
                logError("pending staging path invalid; queue entry preserved: \(item.id)")
                continue
            }
            if !fm.fileExists(atPath: staging.path) {
                logError("pending staging file missing; queue entry preserved: \(item.id)")
            }
        }

        }


    @discardableResult

    private func savePendingWallpapers(_ items: [PendingWallpaper]) -> Bool {

        pendingMutationLock.lock()

        defer { pendingMutationLock.unlock() }

        guard !pendingQueueLoadFailed else {

            logError("pending queue write blocked: original queue could not be recovered")

            publish {

                self.notice = Notice(message: Loc.t("pending.err.persist"))

            }

            return false

        }

        guard isValidPendingRecords(items) else {

            logError("pending queue write blocked: invalid or duplicate filename/identifier")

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
        guard let mutation = fileOperationCoordinator.beginPendingMutation(id: item.id) else {
            return
        }
        defer { mutation.finish() }

        pendingMutationLock.lock()
        defer { pendingMutationLock.unlock() }

        guard let current = pendingWallpapers.first(where: { $0.id == item.id }) else {
            return
        }

        guard let source = validatedPendingFile(current),
              FileManager.default.fileExists(atPath: source.path) else {
            logError("pending discard blocked: staging path invalid or file missing: \(current.id)")
            publish {
                self.notice = Notice(message: Loc.t("pending.err.persist"))
            }
            return
        }

        let originalQueue = pendingWallpapers
        let remaining = originalQueue.filter { $0.id != current.id }

        guard savePendingWallpapers(remaining) else {
            return
        }

        do {
            try FileManager.default.removeItem(at: source)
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

    func thumbnailURL(_ filename: String) -> URL? {
        guard isSafeBasename(filename, extensions: ["jpg"]),
              (try? FileManager.default.destinationOfSymbolicLink(atPath: thumbsDir.path)) == nil,
              let dirValues = try? thumbsDir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              dirValues.isDirectory == true,
              dirValues.isSymbolicLink != true else { return nil }

        let url = thumbsDir.appendingPathComponent(filename, isDirectory: false)
        let fm = FileManager.default
        guard (try? fm.destinationOfSymbolicLink(atPath: url.path)) == nil else { return nil }

        if fm.fileExists(atPath: url.path) {
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  (attrs[.type] as? FileAttributeType) == .typeRegular else { return nil }
        }
        return url
    }

    /// Generates the square thumbnail for a video. Independent of the .tendies pipeline: failure only means "no thumbnail".
    func makeThumbnail(for video: URL, id: String) -> String? {
        guard isSafeIdentifier(id) else { return nil }
        let name = id + ".jpg"
        guard let destination = thumbnailURL(name) else { return nil }
        let ok = ThumbnailService.generate(video: video, to: destination)
        if !ok { logError("thumbnail generation failed for \(video.lastPathComponent)") }
        return ok ? name : nil
    }

    /// Deletes a thumbnail unless another pending item or saved record still uses it.
    private func releaseThumbnail(_ filename: String?, excludingPending: String? = nil, excludingMeta: String? = nil) {
        guard let filename = filename else { return }
        let usedByPending = pendingWallpapers.contains {
            $0.thumbnailFilename == filename && $0.id != excludingPending
        }
        let usedByMeta = wallpaperMeta.values.contains {
            $0.thumbnailFilename == filename && $0.id != excludingMeta
        }
        guard !usedByPending && !usedByMeta else { return }
        guard let url = thumbnailURL(filename) else {
            logError("thumbnail deletion blocked: unsafe path")
            return
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            guard (try? fm.destinationOfSymbolicLink(atPath: url.path)) == nil,
                  let attrs = try? fm.attributesOfItem(atPath: url.path),
                  (attrs[.type] as? FileAttributeType) == .typeRegular else {
                logError("thumbnail deletion blocked: invalid file")
                return
            }
            do {
                try fm.removeItem(at: url)
                guard !fm.fileExists(atPath: url.path) else {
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

    private func isValidDeletionJournalEntry(_ entry: DeletionJournalEntry) -> Bool {
        guard isSafeIdentifier(entry.id),
              isSafeBasename(entry.outputFilename, extensions: ["tendies"]),
              entry.outputPath.hasPrefix("/"),
              URL(fileURLWithPath: entry.outputPath).lastPathComponent == entry.outputFilename else {
            return false
        }
        return true
    }

    private func persistDeletionJournal(_ entry: DeletionJournalEntry) -> Bool {
        guard isValidDeletionJournalEntry(entry),
              let data = try? JSONEncoder().encode(entry) else {
            logError("deletion journal write blocked: invalid entry")
            return false
        }

        do {
            return try metaQueue.sync {
                guard !FileManager.default.fileExists(atPath: self.deletionJournalURL.path) else {
                    self.logError("deletion journal write blocked: unresolved journal already exists")
                    return false
                }
                try data.write(to: self.deletionJournalURL, options: .atomic)
                return true
            }
        } catch {
            logError("deletion journal persistence failed: \(error)")
            return false
        }
    }

    private func loadDeletionJournal() -> DeletionJournalEntry? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: deletionJournalURL.path) else { return nil }

        do {
            let data = try Data(contentsOf: deletionJournalURL)
            let entry = try JSONDecoder().decode(DeletionJournalEntry.self, from: data)
            guard isValidDeletionJournalEntry(entry) else {
                logError("deletion journal recovery blocked: invalid record")
                return nil
            }
            return entry
        } catch {
            logError("deletion journal recovery blocked: unreadable record: \(error)")
            return nil
        }
    }

    private func clearDeletionJournal() -> Bool {
        guard FileManager.default.fileExists(atPath: deletionJournalURL.path) else {
            return true
        }
        do {
            try metaQueue.sync {
                try FileManager.default.removeItem(at: self.deletionJournalURL)
            }
            return !FileManager.default.fileExists(atPath: deletionJournalURL.path)
        } catch {
            logError("deletion journal removal failed: \(error)")
            return false
        }
    }

    /// Recovers an interrupted external deletion without deleting an unverified file.
    private func recoverInterruptedDeletion() {
        guard FileManager.default.fileExists(atPath: deletionJournalURL.path) else {
            return
        }

        guard let entry = loadDeletionJournal() else {
            logError("deletion recovery blocked: journal exists but is unreadable or invalid")
            return
        }

        guard !metaLoadFailed,
              let folder = resolveOutputFolder(),
              folder.startAccessingSecurityScopedResource() else {
            logError("deletion recovery deferred: metadata or output folder unavailable")
            return
        }
        defer { folder.stopAccessingSecurityScopedResource() }

        let fm = FileManager.default
        guard (try? fm.destinationOfSymbolicLink(atPath: folder.path)) == nil,
              let folderValues = try? folder.resourceValues(
                  forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
              ),
              folderValues.isDirectory == true,
              folderValues.isSymbolicLink != true else {
            logError("deletion recovery blocked: selected output folder is not a safe directory")
            return
        }

        let target = URL(fileURLWithPath: entry.outputPath).standardizedFileURL
        guard target.lastPathComponent == entry.outputFilename,
              target.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else {
            logError("deletion recovery blocked: journal path does not match selected folder")
            return
        }
        let exists = fm.fileExists(atPath: target.path)
        let currentMeta = wallpaperMeta[entry.outputFilename]

        if let meta = currentMeta {
            guard meta.id == entry.id,
                  meta.outputFilename == entry.outputFilename,
                  URL(fileURLWithPath: meta.outputPath).standardizedFileURL == target else {
                logError("deletion recovery blocked: metadata identity mismatch")
                return
            }

            if exists {
                guard let values = try? target.resourceValues(
                    forKeys: [.isSymbolicLinkKey, .fileResourceTypeKey]
                ),
                values.isSymbolicLink == false,
                values.fileResourceType == .regular else {
                    logError("deletion recovery blocked: existing target is not a regular file")
                    return
                }

                // The physical deletion did not complete. Preserve both file and metadata.
                guard clearDeletionJournal() else {
                    logError("deletion recovery deferred: journal could not be cleared")
                    return
                }
                logError("interrupted deletion cancelled safely: \(entry.outputFilename)")
                return
            }

            // The file is gone; finish the metadata side of the interrupted transaction.
            wallpaperMeta[entry.outputFilename] = nil
            guard persistWallpaperMeta() else {
                wallpaperMeta[entry.outputFilename] = meta
                logError("deletion recovery deferred: metadata persistence failed")
                return
            }

            guard clearDeletionJournal() else {
                logError("deletion recovery deferred: completed journal could not be cleared")
                return
            }
            if let thumbnail = meta.thumbnailFilename {
                releaseThumbnail(thumbnail, excludingMeta: meta.id)
            }
            logError("interrupted deletion completed during recovery: \(entry.outputFilename)")
            return
        }

        guard !exists else {

            logError("deletion recovery blocked: target exists without matching metadata")

            return

        }

        // Both sides are already absent; only the durable journal remains.

        guard clearDeletionJournal() else {

            logError("deletion recovery deferred: final journal cleanup failed")

            return

        }

        logError("interrupted deletion finalized: \(entry.outputFilename)")

    }

    private func loadWallpaperMeta() {
        let fm = FileManager.default
        let primaryExists = fm.fileExists(atPath: metaURL.path)
        let backupExists = fm.fileExists(atPath: metaBackupURL.path)

        func failClosed(_ reason: String) {
            wallpaperMeta = [:]
            metaLoadFailed = true
            logError("metadata blocked; original files preserved: \(reason)")
            publish {
                self.notice = Notice(message: Loc.t("meta.err.corrupt"))
            }
        }

        func decode(_ url: URL) -> (Data, [WallpaperMeta])? {
            guard let data = try? Data(contentsOf: url),
                  let list = try? JSONDecoder().decode([WallpaperMeta].self, from: data) else {
                return nil
            }
            return (data, list)
        }

        func activate(_ items: [WallpaperMeta]) {
            wallpaperMeta = Dictionary(
                uniqueKeysWithValues: items.map { ($0.outputFilename, $0) }
            )
            metaLoadFailed = false
        }

        guard primaryExists || backupExists else {
            wallpaperMeta = [:]
            metaLoadFailed = false
            return
        }

        if primaryExists, let primary = decode(metaURL) {
            guard isValidMetadataRecords(primary.1) else {
                failClosed("primary contains invalid or duplicate records")
                return
            }

            activate(primary.1)
            do {
                try primary.0.write(to: metaBackupURL, options: .atomic)
            } catch {
                logError("metadata backup refresh failed: \(error)")
            }
            return
        }

        guard let backup = decode(metaBackupURL) else {
            failClosed("metadata primary/backup unreadable")
            return
        }

        guard isValidMetadataRecords(backup.1) else {
            failClosed("metadata backup contains invalid or duplicate records")
            return
        }

        if primaryExists {
            let archive = metaURL.deletingLastPathComponent()
                .appendingPathComponent("MJ-Meta.corrupt-\(UUID().uuidString).json")

            do {
                try fm.copyItem(at: metaURL, to: archive)
            } catch {
                failClosed("could not archive corrupt primary: \(error)")
                return
            }
        }

        do {
            try backup.0.write(to: metaURL, options: .atomic)
            activate(backup.1)
            logError("metadata restored from validated backup")
            publish {
                self.notice = Notice(message: Loc.t("meta.err.restored"))
            }
        } catch {
            failClosed("metadata backup restore failed: \(error)")
        }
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

        var recovered: [(PendingWallpaper, URL, URL, URL)] = []
        for item in pendingWallpapers {
            guard let meta = wallpaperMeta.values.first(where: { $0.id == item.id }),
                  let staging = validatedPendingFile(item),
                  let video = validatedPendingVideo(item),
                  FileManager.default.fileExists(atPath: staging.path),
                  FileManager.default.fileExists(atPath: video.path) else {
                continue
            }

            let output = folder.appendingPathComponent(meta.outputFilename)

            let size = ((try? FileManager.default.attributesOfItem(atPath: output.path))?[.size] as? NSNumber)?.int64Value ?? 0

            guard output.pathExtension.lowercased() == "tendies",

                  output.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL,

                  URL(fileURLWithPath: meta.outputPath).standardizedFileURL == output.standardizedFileURL,

                  FileManager.default.fileExists(atPath: output.path),

                  size > 0,

                  FileManager.default.contentsEqual(atPath: staging.path, andPath: output.path) else {

                continue

            }

            recovered.append((item, output, staging, video))

        }

        guard !recovered.isEmpty else { return }

        let recoveredIDs = Set(recovered.map { $0.0.id })

        let remaining = pendingWallpapers.filter { !recoveredIDs.contains($0.id) }

        guard savePendingWallpapers(remaining) else {

            logError("delivery recovery deferred: pending queue could not be saved")

            return

        }

        for (item, output, staging, video) in recovered {

            do {

                if FileManager.default.fileExists(atPath: staging.path) {

                    try FileManager.default.removeItem(at: staging)

                }

            } catch {

                logError("recovered staging cleanup failed: \(error)")

            }

            record(video: video, output: output, ok: true,

                   report: item.report, elapsed: item.elapsed)

            logError("interrupted delivery recovered: \(output.lastPathComponent)")

        }

        refreshStorageStats()

    }



    @discardableResult
    private func persistWallpaperMeta() -> Bool {
        guard !metaLoadFailed else {
            logError("metadata write blocked: existing metadata could not be recovered")
            return false
        }

        let list = Array(wallpaperMeta.values)

        guard isValidMetadataRecords(list) else {

            logError("metadata write blocked: invalid or duplicate records")

            publish {

                self.notice = Notice(message: Loc.t("meta.err.corrupt"))

            }

            return false

        }

        guard let data = try? JSONEncoder().encode(list) else {

            logError("metadata encoding failed")

            return false

        }

        do {

            try metaQueue.sync {

                try data.write(to: self.metaURL, options: .atomic)

            }

        } catch {

            logError("wallpaper metadata persistence failed: \(error)")

            publish {

                self.notice = Notice(message: Loc.t("pending.err.persist"))

            }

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
        // URL alone does not prove ownership of an external file.
        logError("delivery rollback skipped: file ownership cannot be verified: \(url.lastPathComponent)")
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
        guard let source = validatedPendingFile(item),
              let video = validatedPendingVideo(item),
              FileManager.default.fileExists(atPath: source.path),
              FileManager.default.fileExists(atPath: video.path) else {
            logError("pending delivery blocked: source path validation or existence check failed: \(item.id)")
            let failure = DeliveryResult(shareURL: pendingFile(item), errorKey: "pending.err.persist")
            DispatchQueue.main.async {
                self.notice = Notice(message: Loc.t("pending.err.persist"))
                completion(failure)
            }
            return
        }

        guard let mutation = fileOperationCoordinator.beginPendingMutation(id: item.id) else {
            let failure = DeliveryResult(shareURL: source, errorKey: "pending.err.persist")
            DispatchQueue.main.async { completion(failure) }
            return
        }
        guard updatePendingName(item.id, name: name) else {
            mutation.finish()
            let failure = DeliveryResult(shareURL: source, errorKey: "pending.err.persist")
            DispatchQueue.main.async { completion(failure) }
            return
        }
        let fallback = (item.videoFilename as NSString).deletingPathExtension
        DispatchQueue.global(qos: .userInitiated).async {
            let delivery = self.deliver(source, named: name, fallbackName: fallback)
            if let failure = delivery.message {
                mutation.finish()
                self.logError("delivery failed for \(item.videoFilename): \(failure)")
                DispatchQueue.main.async { completion(delivery) }
                return
            }
            DispatchQueue.main.async {
                defer { mutation.finish() }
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
        guard !pendingQueueLoadFailed, !metaLoadFailed,
              isValidPendingRecords(pendingWallpapers),
              isValidMetadataRecords(Array(wallpaperMeta.values)) else {
            logError("cleanup blocked: pending or metadata validation failed")
            DispatchQueue.main.async {
                self.notice = Notice(message: Loc.t("pending.err.persist"))
                completion?()
            }
            return
        }

        guard let cleanup = fileOperationCoordinator.beginCleanup() else {
            logError("cleanup deferred: file operations are active")
            DispatchQueue.main.async {
                self.notice = Notice(message: Loc.t("pending.err.persist"))
                completion?()
            }
            return
        }

        let pending = pendingWallpapers
        let metas = Array(wallpaperMeta.values)

        ioQueue.async {
            defer { cleanup.finish() }

            let fm = FileManager.default

            let keepStaging = Set(pending.map { $0.stagingFilename })
            let keepThumbs = Set(
                pending.compactMap { $0.thumbnailFilename } +
                metas.compactMap { $0.thumbnailFilename }
            )

            func inspectDirectory(
                _ directory: URL,
                allowedExtensions: Set<String>
            ) throws -> [URL] {
                let root = try directory.resourceValues(forKeys: [
                    .isDirectoryKey, .isSymbolicLinkKey
                ])

                guard root.isDirectory == true,
                      root.isSymbolicLink != true else {
                    throw NSError(
                        domain: "MJWallpaper.Cleanup",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Unsafe cleanup directory"]
                    )
                }

                let entries = try fm.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [
                        .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey
                    ]
                )

                var files: [URL] = []

                for url in entries where !url.lastPathComponent.hasPrefix(".") {
                    let values = try url.resourceValues(forKeys: [
                        .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey
                    ])

                    guard values.isSymbolicLink != true,
                          values.isRegularFile == true,
                          values.isDirectory != true,
                          allowedExtensions.contains(url.pathExtension.lowercased()) else {
                        throw NSError(
                            domain: "MJWallpaper.Cleanup",
                            code: 2,
                            userInfo: [
                                NSLocalizedDescriptionKey:
                                    "Unexpected item in cleanup directory: \(url.lastPathComponent)"
                            ]
                        )
                    }

                    files.append(url)

                }

                return files

            }

            do {

                // Preflight all directories before deleting anything.

                _ = try inspectDirectory(

                    self.libraryDir,

                    allowedExtensions: self.allowedVideoExtensions

                )

                let staging = try inspectDirectory(

                    self.outputDir,

                    allowedExtensions: ["tendies"]

                )

                let thumbnails = try inspectDirectory(

                    self.thumbsDir,

                    allowedExtensions: ["jpg"]

                )

                func removeUnused(_ files: [URL], keeping names: Set<String>) {

                    for url in files where !names.contains(url.lastPathComponent) {

                        do {

                            try fm.removeItem(at: url)

                            if url.deletingLastPathComponent().standardizedFileURL ==

                                self.thumbsDir.standardizedFileURL {

                                ThumbnailCache.shared.remove(url.lastPathComponent)

                            }

                        } catch {

                            self.logError(

                                "cleanup item removal failed: \(url.lastPathComponent): \(error)"

                            )

                        }

                    }

                }

                // Imported library videos are persistent user data; never delete them here.

                removeUnused(staging, keeping: keepStaging)

                removeUnused(thumbnails, keeping: keepThumbs)

                self.logError("validated cleanup finished")

                self.reload()

                self.refreshStorageStats()

            } catch {

                self.logError("cleanup aborted before deletion: \(error)")

                DispatchQueue.main.async {

                    self.notice = Notice(message: Loc.t("pending.err.persist"))

                }

            }

            DispatchQueue.main.async {

                completion?()

            }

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
            let probe = url.appendingPathComponent(".mj-wallpaper-access-test-\(UUID().uuidString)")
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
        guard let operation = fileOperationCoordinator.beginOperation(
            kind: "import",
            protectedURLs: urls
        ) else {
            var summary = ImportSummary()
            summary.failures.append("Import deferred: file operations are active")
            DispatchQueue.main.async {
                self.notice = Notice(message: Loc.t("pending.err.persist"))
                completion?(summary)
            }
            return
        }

        ioQueue.async {
            defer { operation.finish() }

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
                if !done.failures.isEmpty {
                    self.notice = Notice(message: done.failures.joined(separator: "\n"))
                }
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
        guard let operation = fileOperationCoordinator.beginOperation(
            kind: "external-delete",
            protectedURLs: [u]
        ) else {
            DispatchQueue.main.async {
                self.notice = Notice(message: Loc.t("deliver.err.save"))
            }
            return
        }

        ioQueue.async {
            var handedOff = false
            defer {
                if !handedOff {
                    operation.finish()
                }
            }

            guard u.isFileURL,
                  u.pathExtension.lowercased() == "tendies" else {
                self.logError("external output delete rejected: invalid file URL or extension")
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

            let target = u.standardizedFileURL
            let outputFolder = folder.standardizedFileURL

            guard target.deletingLastPathComponent() == outputFolder else {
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

            guard (try? fm.destinationOfSymbolicLink(atPath: folder.path)) == nil,
                  let folderValues = try? folder.resourceValues(
                      forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
                  ),
                  folderValues.isDirectory == true,
                  folderValues.isSymbolicLink != true else {
                self.logError("external output delete rejected: unsafe output folder")
                DispatchQueue.main.async {
                    self.notice = Notice(message: Loc.t("deliver.err.save"))
                }
                return
            }

            func isRegularNonSymbolicFile(at url: URL) -> Bool {
                guard let values = try? url.resourceValues(
                    forKeys: [.isSymbolicLinkKey, .fileResourceTypeKey]
                ) else {
                    return false
                }



                return values.isSymbolicLink == false &&

                       values.fileResourceType == .regular

            }

            guard fm.fileExists(atPath: target.path),

                  isRegularNonSymbolicFile(at: target) else {

                self.logError("external output delete rejected: target missing or unsafe")

                DispatchQueue.main.async {

                    self.notice = Notice(message: Loc.t("deliver.err.save"))

                    self.reload()

                }

                return

            }

            let key = target.lastPathComponent

            guard let selectedMeta = DispatchQueue.main.sync(execute: { () -> WallpaperMeta? in

                guard !self.metaLoadFailed else {

                    self.notice = Notice(message: Loc.t("meta.err.corrupt"))

                    return nil

                }

                guard let meta = self.wallpaperMeta[key],

                      meta.outputFilename == key,

                      URL(fileURLWithPath: meta.outputPath).standardizedFileURL == target else {

                    self.notice = Notice(message: Loc.t("deliver.err.save"))

                    return nil

                }

                return meta

            }) else {

                self.logError("external output delete blocked: metadata ownership could not be verified")

                return

            }

            let journal = DeletionJournalEntry(

                id: selectedMeta.id,

                outputFilename: key,

                outputPath: target.path,

                createdAt: Date()

            )

            guard self.persistDeletionJournal(journal) else {

                self.logError("external output delete blocked: deletion journal could not be persisted")

                DispatchQueue.main.async {

                    self.notice = Notice(message: Loc.t("deliver.err.save"))

                }

                return

            }

            do {

                var coordinationError: NSError?

                var removalError: Error?

                NSFileCoordinator(filePresenter: nil).coordinate(

                    writingItemAt: target,

                    options: .forDeleting,

                    error: &coordinationError

                ) { coordinatedURL in

                    do {

                        guard coordinatedURL.standardizedFileURL == target,

                              isRegularNonSymbolicFile(at: coordinatedURL) else {

                            throw NSError(

                                domain: "MJWallpaper.Delete",

                                code: 2,

                                userInfo: [

                                    NSLocalizedDescriptionKey:

                                        "Deletion target changed or is not a regular file"

                                ]

                            )

                        }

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

                guard !fm.fileExists(atPath: target.path) else {

                    throw NSError(

                        domain: "MJWallpaper.Delete",

                        code: 1,

                        userInfo: [

                            NSLocalizedDescriptionKey:

                                "File still exists after coordinated deletion"

                        ]

                    )

                }

            } catch {

                self.logError("external output delete failed: \(error)")

                if fm.fileExists(atPath: target.path),

                   isRegularNonSymbolicFile(at: target) {

                    if !self.clearDeletionJournal() {

                        self.logError("CRITICAL: failed deletion journal could not be cleared; recovery required")

                    }

                } else {

                    self.logError("external output delete outcome is ambiguous; journal preserved for recovery")

                }

                DispatchQueue.main.async {

                    self.notice = Notice(message: Loc.t("deliver.err.save"))

                    self.reload()

                }

                return

            }

            let metadataCommitted = DispatchQueue.main.sync {

                guard !self.metaLoadFailed,

                      let current = self.wallpaperMeta[key],

                      current.id == selectedMeta.id,

                      current.outputFilename == key,

                      URL(fileURLWithPath: current.outputPath).standardizedFileURL == target else {

                    self.logError("CRITICAL: deleted file metadata identity changed; journal preserved")

                    self.notice = Notice(message: Loc.t("deliver.err.save"))

                    return false

                }

                self.wallpaperMeta[key] = nil

                guard self.persistWallpaperMeta() else {

                    self.wallpaperMeta[key] = current

                    self.logError("CRITICAL: metadata persistence failed after physical deletion; journal preserved")

                    self.notice = Notice(message: Loc.t("pending.err.persist"))

                    return false

                }

                return true

            }

            guard metadataCommitted else {

                DispatchQueue.main.async {

                    self.reload()

                }

                return

            }

            if !self.clearDeletionJournal() {

                self.logError("deletion completed but journal cleanup failed; startup recovery will reconcile it")

            }

            handedOff = true

            DispatchQueue.main.async {

                defer { operation.finish() }

                self.releaseThumbnail(

                    selectedMeta.thumbnailFilename,

                    excludingMeta: selectedMeta.id

                )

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

        func isNameCollision(_ error: Error) -> Bool {
            let nsError = error as NSError
            return nsError.code == NSFileWriteFileExistsError
                || (error as? CocoaError)?.code == .fileWriteFileExists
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

        let temporaryDirectory = folder.appendingPathComponent(
            ".mj-delivery-\(UUID().uuidString)",
            isDirectory: true
        )

        do {
            try FileManager.default.createDirectory(
                at: temporaryDirectory,
                withIntermediateDirectories: false
            )
        } catch {
            logError("delivery temporary directory creation failed: \(error)")
            return failure(error.localizedDescription)
        }

        defer {
            do {
                try FileManager.default.removeItem(at: temporaryDirectory)
            } catch {
                logError("delivery temporary directory cleanup failed: \(error)")
            }
        }

        let temporaryFile = temporaryDirectory.appendingPathComponent("payload.tendies")
        var copyCoordinationError: NSError?
        var copyError: Error?

        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: file,
            options: [],
            writingItemAt: temporaryFile,
            options: [],
            error: &copyCoordinationError
        ) { sourceURL, temporaryURL in
            do {
                try FileManager.default.copyItem(at: sourceURL, to: temporaryURL)
            } catch {
                copyError = error
            }
        }

        if let error = copyCoordinationError ?? copyError {
            logError("delivery temporary copy failed: \(error)")
            return failure(error.localizedDescription)
        }

        let temporarySize = ((try? FileManager.default.attributesOfItem(atPath: temporaryFile.path))?[.size] as? NSNumber)?.int64Value ?? 0
        guard FileManager.default.fileExists(atPath: temporaryFile.path),
              temporarySize == sourceSize,
              temporarySize > 0 else {
            logError("delivery temporary file verification failed")
            return failure("Temporary file verification failed")

        }

        let base = AppStore.cleanName(requestedName, fallback: fallbackName)

        var deliveredURL: URL?

        var finalError: Error?

        for _ in 0..<4 {

            let candidate = uniqueURL(in: folder, base: base, ext: "tendies")

            var moveCoordinationError: NSError?

            var moveError: Error?

            NSFileCoordinator(filePresenter: nil).coordinate(

                writingItemAt: candidate,

                options: [],

                error: &moveCoordinationError

            ) { destinationURL in

                do {

                    try FileManager.default.moveItem(

                        at: temporaryFile,

                        to: destinationURL

                    )

                } catch {

                    moveError = error

                }

            }

            if let error = moveCoordinationError ?? moveError {

                if isNameCollision(error) {

                    continue

                }

                finalError = error

                break

            }

            deliveredURL = candidate

            break

        }

        if let error = finalError {

            logError("external delivery move failed: \(error)")

            return failure(error.localizedDescription)

        }

        guard let destination = deliveredURL else {

            logError("external delivery could not reserve a destination")

            return failure("Unable to create a unique destination")

        }

        let destinationSize = ((try? FileManager.default.attributesOfItem(atPath: destination.path))?[.size] as? NSNumber)?.int64Value ?? 0

        guard FileManager.default.fileExists(atPath: destination.path),

              destinationSize == sourceSize,

              destinationSize > 0 else {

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
        guard let cleanup = fileOperationCoordinator.beginCleanup() else {
            logError("temporary cleanup deferred: file operations are active")
            return
        }

        ioQueue.async {
            defer { cleanup.finish() }

            let fm = FileManager.default
            let supportedExtensions = Set(VideoProbe.supportedExtensions)

            for url in (try? fm.contentsOfDirectory(at: self.libraryDir, includingPropertiesForKeys: nil)) ?? [] {
                let name = url.lastPathComponent
                guard name.hasPrefix(".import-") else { continue }

                let suffix = String(name.dropFirst(".import-".count))
                guard let separator = suffix.lastIndex(of: ".") else { continue }

                let identifier = String(suffix[..<separator])
                let ext = String(suffix[suffix.index(after: separator)...]).lowercased()

                guard UUID(uuidString: identifier) != nil,
                      supportedExtensions.contains(ext),
                      let attributes = try? fm.attributesOfItem(atPath: url.path),
                      let fileType = attributes[.type] as? FileAttributeType,
                      fileType == .typeRegular else {
                    continue
                }

                try? fm.removeItem(at: url)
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
