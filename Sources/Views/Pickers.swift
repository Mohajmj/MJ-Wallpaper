import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Photos picker (PHPicker needs no photo-library permission). Every chosen video is copied out of the
/// provider's short-lived temp file *synchronously inside the callback* into a private `mj-import-*` folder,
/// keeping its original file name. The store later moves it into the library and deletes that folder.
struct PhotoVideoPicker: UIViewControllerRepresentable {
    var selectionLimit: Int = 0
    var onPick: ([URL]) -> Void
    var onError: (String) -> Void
    /// Called as soon as the picker closes (before the chosen videos finish copying) so the sheet can be dismissed.
    var onFinish: () -> Void = {}

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var c = PHPickerConfiguration()
        c.filter = .videos
        c.selectionLimit = selectionLimit                       // multiple selection
        let p = PHPickerViewController(configuration: c)
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coord { Coord(onPick, onError, onFinish) }

    final class Coord: NSObject, PHPickerViewControllerDelegate {
        let onPick: ([URL]) -> Void
        let onError: (String) -> Void
        let onFinish: () -> Void
        init(_ f: @escaping ([URL]) -> Void, _ e: @escaping (String) -> Void, _ c: @escaping () -> Void) { onPick = f; onError = e; onFinish = c }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            DispatchQueue.main.async { self.onFinish() }
            guard !results.isEmpty else { return }
            let group = DispatchGroup()
            let lock = NSLock()
            var urls: [URL] = []
            var errors: [String] = []
            for r in results {
                let provider = r.itemProvider
                let typeID = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .movie) == true } ?? UTType.movie.identifier
                group.enter()
                provider.loadFileRepresentation(forTypeIdentifier: typeID) { url, error in
                    defer { group.leave() }
                    guard let url = url else {
                        lock.lock(); errors.append(error?.localizedDescription ?? "Video URL unavailable"); lock.unlock()
                        return
                    }
                    // The provider deletes `url` as soon as this closure returns: copy NOW.
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mj-import-" + UUID().uuidString)
                    let tmp = dir.appendingPathComponent(url.lastPathComponent)
                    do {
                        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        try FileManager.default.copyItem(at: url, to: tmp)
                        lock.lock(); urls.append(tmp); lock.unlock()
                    } catch {
                        try? FileManager.default.removeItem(at: dir)
                        lock.lock(); errors.append(error.localizedDescription); lock.unlock()
                    }
                }
            }
            group.notify(queue: .main) {
                if !errors.isEmpty { self.onError(errors.joined(separator: "\n")) }
                if !urls.isEmpty { self.onPick(urls) }
            }
        }
    }
}

/// Files picker for videos (iCloud Drive, On My Device, third-party providers).
/// URLs are security-scoped: the store starts/stops access around the copy.
struct VideoFilePicker: UIViewControllerRepresentable {
    var onPick: ([URL]) -> Void
    var onCancel: () -> Void = {}

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.movie], asCopy: true)
        p.allowsMultipleSelection = true
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coord { Coord(onPick, onCancel) }

    final class Coord: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        let onCancel: () -> Void
        init(_ f: @escaping ([URL]) -> Void, _ c: @escaping () -> Void) { onPick = f; onCancel = c }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onPick(urls) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onCancel() }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    /// Extra security-scoped URLs (the chosen output folder) kept open while the share sheet is visible.
    var scopeURLs: [URL] = []

    final class Coordinator {
        var scopedURLs: [URL] = []

        func begin(_ items: [Any]) {
            for case let url as URL in items {
                if url.startAccessingSecurityScopedResource() {
                    scopedURLs.append(url)
                }
            }
        }

        func end() {
            scopedURLs.forEach { $0.stopAccessingSecurityScopedResource() }
            scopedURLs.removeAll()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        context.coordinator.begin(items + scopeURLs)
        return UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}

    static func dismantleUIViewController(_ vc: UIActivityViewController, coordinator: Coordinator) {
        coordinator.end()
    }
}

struct FolderPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void
    var onCancel: () -> Void

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: FolderPicker

        init(_ parent: FolderPicker) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let folder = urls.first else {
                parent.onCancel()
                return
            }
            parent.onPick(folder)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
