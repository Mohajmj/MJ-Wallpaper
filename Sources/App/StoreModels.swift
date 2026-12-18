import Foundation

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

/// Durable intent record for recovering an interrupted external wallpaper deletion.
struct DeletionJournalEntry: Codable {
    var id: String
    var outputFilename: String
    var outputPath: String
    var createdAt: Date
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
