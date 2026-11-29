import SwiftUI

// MARK: - Naming card (after conversion, and from the "waiting to be saved" list)

/// Compact card shown over the app. Same save logic for a fresh conversion and for a waiting item.
struct NamingCard: View {
    @EnvironmentObject var store: AppStore
    let item: PendingWallpaper
    var onSaved: (DeliveryResult) -> Void
    var onLater: () -> Void

    @State private var name: String
    @State private var preview: String?
    @State private var saving = false
    @State private var message: String?

    init(item: PendingWallpaper, onSaved: @escaping (DeliveryResult) -> Void, onLater: @escaping () -> Void) {
        self.item = item
        self.onSaved = onSaved
        self.onLater = onLater
        // Default: the original video name (without extension), unless a name was already typed earlier.
        let original = (item.videoFilename as NSString).deletingPathExtension
        _name = State(initialValue: item.proposedName.isEmpty ? original : item.proposedName)
    }

    private var fallback: String { (item.videoFilename as NSString).deletingPathExtension }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                ThumbnailView(filename: item.thumbnailFilename, side: 56)
                VStack(alignment: .leading, spacing: 4) {
                    L("naming.title").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    L("naming.subtitle").font(.system(size: 12)).foregroundColor(.white.opacity(0.6))
                }
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 8) {
                L("naming.field").font(.system(size: 11, weight: .bold)).kerning(1.2).foregroundColor(.white.opacity(0.5))
                TextField(Loc.t("settings.output.name.placeholder"), text: $name)
                    .disableAutocorrection(true)
                    .disabled(saving)
                    .foregroundColor(.white)
                    .padding(.horizontal, 14).frame(height: 48)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(MJ.blue.opacity(0.45), lineWidth: 1))

                // The user sees the exact final name before saving.
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "doc.badge.checkmark").font(.system(size: 12)).foregroundColor(MJ.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        L("naming.final").font(.system(size: 10)).foregroundColor(.white.opacity(0.5))
                        Text(preview ?? "…").font(.system(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }

            if let m = message {
                Text(m).font(.system(size: 12)).foregroundColor(MJ.danger).frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(spacing: 10) {
                Button(action: save) {
                    HStack(spacing: 8) {
                        if saving { ProgressView().progressViewStyle(CircularProgressViewStyle(tint: .white)) }
                        Text(Loc.t(saving ? "settings.output.saving" : (message == nil ? "settings.output.save" : "naming.retry")))
                            .font(.system(size: 16, weight: .bold))
                    }
                }
                .buttonStyle(MJPrimaryButtonStyle(enabled: !saving)).disabled(saving)

                Button(action: onLater) { L("settings.output.later").font(.system(size: 15, weight: .semibold)) }
                    .buttonStyle(MJSecondaryButtonStyle()).disabled(saving)
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(LinearGradient(gradient: Gradient(colors: [Color(red: 0.09, green: 0.09, blue: 0.20), Color(red: 0.06, green: 0.06, blue: 0.14)]),
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: Color.black.opacity(0.5), radius: 30, y: 12)
        )
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
            .stroke(LinearGradient(gradient: Gradient(colors: [MJ.blue.opacity(0.5), MJ.violet.opacity(0.3)]), startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
        .padding(.horizontal, 22)
        .frame(maxWidth: 440)
        .onAppear(perform: refreshPreview)
        .onChange(of: name) { _ in refreshPreview() }
    }

    private func refreshPreview() {
        let current = name
        DispatchQueue.global(qos: .userInitiated).async {
            let result = store.previewUniqueOutputName(current, fallback: fallback)
            DispatchQueue.main.async {
                guard current == name else { return }       // a newer keystroke already replaced this one
                preview = result ?? (AppStore.cleanName(current, fallback: fallback) + ".tendies")
            }
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        message = nil
        store.savePending(item, name: name) { result in
            saving = false
            if let failure = result.message {
                message = failure                 // item and staging file are kept: the user can retry
            } else {
                onSaved(result)
            }
        }
    }
}

// MARK: - Details card

struct DetailsCard: View {
    @EnvironmentObject var store: AppStore
    let output: OutputFile
    let thumbnail: String?
    var onClose: () -> Void

    private struct Row: Identifiable { let id: String; let key: String; let value: String }

    private var rows: [Row] {
        let d = store.details(for: output)
        var r: [Row] = []
        if let v = d.videoName { r.append(Row(id: "v", key: "details.video", value: v)) }
        r.append(Row(id: "f", key: "details.file", value: d.finalName))
        if let date = d.date { r.append(Row(id: "d", key: "details.date", value: MJFormat.dateTime(date, arabic: store.isArabic))) }
        if let s = d.duration, let x = Double(s) { r.append(Row(id: "du", key: "details.duration", value: MJFormat.seconds(x))) }
        if let e = d.elapsed { r.append(Row(id: "e", key: "details.elapsed", value: MJFormat.seconds(e))) }
        if let w = d.width, let h = d.height { r.append(Row(id: "res", key: "details.resolution", value: "\(w) × \(h)")) }
        if let fps = d.fps { r.append(Row(id: "fps", key: "details.fps", value: "\(fps) FPS")) }
        if let n = d.frames { r.append(Row(id: "fr", key: "details.frames", value: "\(n)")) }
        if let n = d.refs { r.append(Row(id: "rf", key: "details.refs", value: "\(n)")) }
        if let n = d.missing { r.append(Row(id: "ms", key: "details.missing", value: "\(n)")) }
        r.append(Row(id: "sz", key: "details.size", value: MJFormat.size(d.size)))
        if let ok = d.zipOK { r.append(Row(id: "zip", key: "details.archive", value: Loc.t(ok ? "details.archive.ok" : "details.archive.bad"))) }
        r.append(Row(id: "p", key: "details.path", value: d.path))
        return r
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                ThumbnailView(filename: thumbnail, side: 56)
                VStack(alignment: .leading, spacing: 3) {
                    L("details.title").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    Text(MJFormat.size(output.size)).font(.system(size: 12)).foregroundColor(.white.opacity(0.55))
                }
                Spacer(minLength: 0)
                MJCircleButton(systemName: "xmark", action: onClose, label: Loc.t("common.close"))
            }
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 3) {
                            L(row.key).font(.system(size: 11, weight: .semibold)).foregroundColor(.white.opacity(0.5))
                            // Full value, even when long: wraps instead of truncating.
                            Text(row.value).font(.system(size: 14, weight: .medium)).foregroundColor(.white)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10)
                        if row.id != rows.last?.id { Divider().background(Color.white.opacity(0.08)) }
                    }
                }
            }
            .frame(maxHeight: 380)
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(LinearGradient(gradient: Gradient(colors: [Color(red: 0.09, green: 0.09, blue: 0.20), Color(red: 0.06, green: 0.06, blue: 0.14)]),
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: Color.black.opacity(0.5), radius: 30, y: 12)
        )
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .padding(.horizontal, 22)
        .frame(maxWidth: 440)
    }
}

/// Dimmed backdrop + centred card with a soft transition.
struct MJOverlay<Content: View>: View {
    var dismiss: (() -> Void)? = nil
    let content: Content
    init(dismiss: (() -> Void)? = nil, @ViewBuilder content: () -> Content) { self.dismiss = dismiss; self.content = content() }
    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
                .onTapGesture { dismiss?() }
            content.transition(.scale(scale: 0.94).combined(with: .opacity))
        }
        .transition(.opacity)
    }
}
