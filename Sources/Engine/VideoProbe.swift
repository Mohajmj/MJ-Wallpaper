import Foundation
import AVFoundation

struct VideoInfo: Equatable {
    var name: String
    var duration: Double      // seconds (same role as ffprobe format=duration)
    var width: Int            // display width (after preferredTransform)
    var height: Int
    var fps: Double
    var sizeBytes: Int64

    /// Rough frame count used for storage / limit pre-flight checks.
    var estimatedFrames: Int {
        let rate = fps > 0 ? fps : 30
        return max(1, Int((duration * rate).rounded(.up)))
    }
}

enum EngineError: Error, LocalizedError {
    case noVideoTrack, noFrames, readerFailed(String), template(String), validation(String), cancelled
    case unsupportedFormat(String)
    case unreadable(String)
    case insufficientStorage(needed: Int64, available: Int64)
    case tooManyFrames(limit: Int)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return Loc.t("err.noVideoTrack")
        case .noFrames: return Loc.t("err.noFrames")
        case .readerFailed(let s): return String(format: Loc.t("err.reader"), s)
        case .template(let s): return String(format: Loc.t("err.template"), s)
        case .validation(let s): return String(format: Loc.t("err.validation"), s)
        case .cancelled: return Loc.t("err.cancelled")
        case .unsupportedFormat(let e): return String(format: Loc.t("err.unsupported"), e.isEmpty ? "?" : e)
        case .unreadable(let n): return String(format: Loc.t("err.unreadable"), n)
        case .insufficientStorage(let need, let have):
            return String(format: Loc.t("err.storage"), Self.mb(need), Self.mb(have))
        case .tooManyFrames(let limit): return String(format: Loc.t("err.tooMany"), limit)
        }
    }
    private static func mb(_ b: Int64) -> String { String(format: "%.0f", Double(b) / 1_048_576) }

    var isCancelled: Bool { if case .cancelled = self { return true }; return false }
}

enum VideoProbe {
    /// Containers AVFoundation can really decode on every supported iOS version.
    /// MKV / AVI are intentionally NOT listed: AVFoundation cannot open them.
    static let supportedExtensions = ["mp4", "mov", "m4v"]
    /// Extensions that may still sit in an old library; listed (so they can be deleted) but never converted.
    static let legacyExtensions = ["mkv", "avi"]

    static func isSupported(_ url: URL) -> Bool { supportedExtensions.contains(url.pathExtension.lowercased()) }

    static func info(url: URL) throws -> VideoInfo {
        let ext = url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { throw EngineError.unsupportedFormat(ext) }
        let asset = AVURLAsset(url: url)
        guard asset.isReadable else { throw EngineError.unreadable(url.lastPathComponent) }
        guard let track = asset.tracks(withMediaType: .video).first else { throw EngineError.noVideoTrack }
        let size = track.naturalSize.applying(track.preferredTransform)
        let duration = CMTimeGetSeconds(asset.duration)
        let w = Int(abs(size.width).rounded()), h = Int(abs(size.height).rounded())
        guard duration.isFinite, duration > 0, w > 0, h > 0 else { throw EngineError.unreadable(url.lastPathComponent) }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return VideoInfo(
            name: url.lastPathComponent,
            duration: duration,
            width: w, height: h,
            fps: Double(track.nominalFrameRate),
            sizeBytes: (attrs?[.size] as? NSNumber)?.int64Value ?? 0)
    }
}
