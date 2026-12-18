import SwiftUI
import UIKit
import ImageIO
import Foundation

private enum TendiesPreviewLoader {
    static func load(url: URL) throws -> UIImage? {
        let archive = try ZipReader(url: url)

        guard let main = archive.entries.first(where: {
            $0.name.contains("Background") && $0.name.hasSuffix("main.caml")
        }),
        let slash = main.name.range(of: "/", options: .backwards) else {
            return nil
        }

        let assetDir = String(main.name[..<slash.upperBound]) + "assets/"
        let caml = String(decoding: try archive.data(main), as: UTF8.self)

        let refRegex = try NSRegularExpression(
            pattern: "<CGImage src=\"([^\"]+)\""
        )
        let fullRange = NSRange(caml.startIndex..., in: caml)
        let matches = refRegex.matches(in: caml, range: fullRange)

        guard !matches.isEmpty, matches.count <= 180 else {
            return nil
        }

        let refs: [String] = matches.compactMap {
            guard let range = Range($0.range(at: 1), in: caml) else {
                return nil
            }
            return String(caml[range])
        }

        guard refs.count == matches.count else {
            return nil
        }

        let durationRegex = try NSRegularExpression(
            pattern: "<animation\\b[^>]*\\bduration=\"([^\"]+)\""
        )

        guard let durationMatch = durationRegex.firstMatch(
            in: caml,
            range: fullRange
        ),
        let durationRange = Range(durationMatch.range(at: 1), in: caml),
        let duration = Double(caml[durationRange]),
        duration.isFinite,
        duration > 0 else {
            return nil
        }

        var frames: [UIImage] = []
        frames.reserveCapacity(refs.count)

        for ref in refs {
            let relative = ref.replacingOccurrences(
                of: "assets/",
                with: ""
            )
            let entryName = assetDir + relative

            guard let entry = archive.entry(named: entryName) else {
                return nil
            }

            let frame: UIImage? = autoreleasepool {
                guard let bytes = try? archive.data(entry) else {
                    return nil
                }

                let data = Data(bytes)

                guard let source = CGImageSourceCreateWithData(
                    data as CFData,
                    nil
                ) else {
                    return nil
                }

                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 220,
                    kCGImageSourceShouldCacheImmediately: true
                ]

                guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
                    source,
                    0,
                    options as CFDictionary
                ) else {
                    return nil
                }

                return UIImage(cgImage: cgImage)
            }

            guard let frame else {
                return nil
            }

            frames.append(frame)
        }

        return UIImage.animatedImage(
            with: frames,
            duration: duration
        )
    }
}

private struct AnimatedUIImageView: UIViewRepresentable {

    let image: UIImage

    func makeUIView(context: Context) -> UIImageView {

        let view = UIImageView()

        view.contentMode = .scaleAspectFill

        view.clipsToBounds = true

        view.image = image

        view.startAnimating()

        return view

    }

    func updateUIView(_ view: UIImageView, context: Context) {

        if view.image !== image {

            view.stopAnimating()

            view.image = image

            view.startAnimating()

        } else if !view.isAnimating {

            view.startAnimating()

        }

    }

    static func dismantleUIView(

        _ view: UIImageView,

        coordinator: ()

    ) {

        view.stopAnimating()

        view.image = nil

    }

}

struct AnimatedWallpaperPreview: View {


    let outputURL: URL

    let fallback: String?

    var side: CGFloat = 76

    @State private var animatedImage: UIImage?

    @State private var loadStarted = false

    var body: some View {

        Group {

            if let animatedImage {

                AnimatedUIImageView(image: animatedImage)

            } else {

                ThumbnailView(filename: fallback, side: side)

            }

        }

        .frame(width: side, height: side)

        .clipShape(

            RoundedRectangle(cornerRadius: 13, style: .continuous)

        )

        .overlay(

            RoundedRectangle(cornerRadius: 13, style: .continuous)

                .stroke(

                    Color.white.opacity(MJ.isNight ? 0.085 : 0.14),

                    lineWidth: 1

                )

        )

        .onAppear(perform: load)
        .onChange(of: outputURL) { _ in
            animatedImage = nil
            loadStarted = false
            load()
        }

    }

    private func load() {

        guard !loadStarted else { return }

        loadStarted = true

        let url = outputURL

        DispatchQueue.global(qos: .userInitiated).async {

            let result = try? TendiesPreviewLoader.load(url: url)

            DispatchQueue.main.async {

                guard outputURL == url else { return }

                animatedImage = result

            }

        }

    }

}
