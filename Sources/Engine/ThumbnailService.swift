import Foundation
import AVFoundation
import CoreGraphics
import ImageIO
import UIKit
import MobileCoreServices

/// Square 1:1 thumbnails for the library rows.
/// Completely separate from `TendiesBuilder`: it only reads the source video, and a failure
/// never affects the .tendies output (the row simply falls back to an icon).
enum ThumbnailService {
    static let side = 256
    static let quality: CGFloat = 0.85

    /// Extracts a representative frame from the ORIGINAL video, centre-crops it to a square and saves a JPEG.
    /// Runs synchronously: call from a background queue.
    static func generate(video: URL, to destination: URL) -> Bool {
        let asset = AVURLAsset(url: video)
        let duration = CMTimeGetSeconds(asset.duration)
        guard duration.isFinite, duration > 0 else { return false }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true          // upright portrait / landscape frames
        generator.maximumSize = CGSize(width: 1024, height: 1024)  // keeps decoding cheap
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

        // Prefer an early-middle frame; fall back to others if it is (nearly) black.
        let candidates = [0.15, 0.5, 0.3, 0.0].map { duration * $0 }
        var fallback: CGImage?
        for t in candidates {
            guard let frame = try? generator.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil),
                  let square = squareThumbnail(from: frame) else { continue }
            if fallback == nil { fallback = square }
            if averageBrightness(square) > 0.05 { return write(square, to: destination) }
        }
        if let f = fallback { return write(f, to: destination) }
        return false
    }

    private static func squareThumbnail(from image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        let s = min(w, h)
        guard s > 0 else { return nil }
        let crop = CGRect(x: (w - s) / 2, y: (h - s) / 2, width: s, height: s)
        guard let cropped = image.cropping(to: crop) else { return nil }
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: side, height: side))
        return ctx.makeImage()
    }

    private static func averageBrightness(_ image: CGImage) -> Double {
        let n = 16
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let base = ctx.data else { return 1 }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        let px = base.bindMemory(to: UInt8.self, capacity: n * n * 4)
        var sum = 0.0
        for i in 0..<(n * n) {
            sum += (0.299 * Double(px[i * 4]) + 0.587 * Double(px[i * 4 + 1]) + 0.114 * Double(px[i * 4 + 2])) / 255.0
        }
        return sum / Double(n * n)
    }

    private static func write(_ image: CGImage, to url: URL) -> Bool {

        let fm = FileManager.default

        let dir = url.deletingLastPathComponent()

        guard url.pathExtension.lowercased() == "jpg",

              (try? fm.destinationOfSymbolicLink(atPath: dir.path)) == nil,

              let dirValues = try? dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),

              dirValues.isDirectory == true,

              dirValues.isSymbolicLink != true,

              (try? fm.destinationOfSymbolicLink(atPath: url.path)) == nil,

              !fm.fileExists(atPath: url.path) else { return false }

        let tmp = dir.appendingPathComponent(".tmp-" + UUID().uuidString)

        defer { try? fm.removeItem(at: tmp) }

        guard let destination = CGImageDestinationCreateWithURL(

            tmp as CFURL, "public.jpeg" as CFString, 1, nil

        ) else { return false }

        CGImageDestinationAddImage(

            destination, image,

            [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary

        )

        guard CGImageDestinationFinalize(destination),

              let size = (try? fm.attributesOfItem(atPath: tmp.path))?[.size] as? NSNumber,

              size.intValue > 0 else { return false }

        do {

            try fm.moveItem(at: tmp, to: url)

            return true

        } catch {

            return false

        }

    }
}

/// Small in-memory cache so scrolling the library never re-decodes JPEGs.
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, UIImage>()
    init() { cache.countLimit = 120 }
    func image(for key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func set(_ image: UIImage, for key: String) { cache.setObject(image, forKey: key as NSString) }
    func remove(_ key: String) { cache.removeObject(forKey: key as NSString) }
}
