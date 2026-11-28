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

struct Notice: Identifiable {
    let id = UUID()
    let message: String
}

struct ImportSummary {
    var imported: [URL] = []
    var failures: [String] = []
}

/// Result of copying a finished wallpaper to the user's chosen folder.
/// `shareURL` is ALWAYS the internal copy (it is never lost, and sharing it needs no folder permission).
struct DeliveryResult {
    var shareURL: URL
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
    private let ud: UserDefaults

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
        ud = defaults
        language = defaults.string(forKey: "lang") ?? "system"
        appearance = defaults.string(forKey: "appearance") ?? "system"
        Loc.lang = language
        do {
            for d in [libraryDir, outputDir] {
                try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            }
        } catch {
            notice = Notice(message: Loc.t("storage.err.create") + "\n" + error.localizedDescription)
            logError("storage directory creation failed: \(error)")
        }
        trimErrorLog()
        cleanTemporaryFiles()
        reload()
    }

    var colorScheme: ColorScheme? { appearance == "light" ? .light : appearance == "dark" ? .dark : nil }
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
            let outs: [OutputFile] = self.list(self.outputDir)
                .filter { $0.pathExtension.lowercased() == "tendies" }
                .map { (u: URL) -> OutputFile in
                    let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                    return OutputFile(url: u, size: Int64(v?.fileSize ?? 0), date: v?.contentModificationDate ?? .distantPast)
                }
                .sorted { $0.date > $1.date }
            let hist = Array(self.readJSONL(self.historyURL, HistoryRecord.self).reversed())
            let reps = Array(self.readJSONL(self.reportsURL, ReportRecord.self).reversed())
            DispatchQueue.main.async {
                self.videos = vids; self.infos = infos; self.outputs = outs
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
            try? FileManager.default.removeItem(at: u)
            self.reload()
        }
    }
    func deleteOutput(_ f: OutputFile) { delete(f.url) }

    func templateURL() -> URL? { Bundle.main.url(forResource: "Video-B-anim", withExtension: "tendies") }

    // MARK: internal output delivery

    func deliver(_ file: URL) -> DeliveryResult {
        let result = DeliveryResult(shareURL: file)
        let expectedDirectory = outputDir.standardizedFileURL
        let actualDirectory = file.deletingLastPathComponent().standardizedFileURL

        guard actualDirectory == expectedDirectory else {
            logError("deliver: rejected file outside internal output directory")
            var failed = result
            failed.errorKey = "deliver.err.save"
            failed.errorDetail = "unexpected output location"
            return failed
        }

        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
        guard FileManager.default.fileExists(atPath: file.path), size > 0 else {
            logError("deliver: output missing or empty: \(file.path)")
            var failed = result
            failed.errorKey = "deliver.err.save"
            failed.errorDetail = "output file missing or empty"
            return failed
        }

        logError("deliver: verified internal file \(file.lastPathComponent), \(size) bytes")
        return result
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
