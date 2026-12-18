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
        VStack(spacing: 14) {
            HStack(spacing: 11) {
                ThumbnailView(filename: item.thumbnailFilename, side: 48)

                VStack(alignment: .leading, spacing: 4) {
                    L("naming.title")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(MJ.text())
                    L("naming.subtitle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(MJ.text(0.58))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(MJ.blue.opacity(0.9))
                    .frame(width: 34, height: 34)
                    .background(MJ.blue.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 7) {
                L("naming.field")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(MJ.text(0.58))

                HStack(spacing: 8) {
                    TextField(Loc.t("settings.output.name.placeholder"), text: $name)
                        .disableAutocorrection(true)
                        .disabled(saving)
                        .foregroundColor(MJ.text())
                        .font(.system(size: 14, weight: .medium))

                    if !name.isEmpty {
                        Button {
                            name = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundColor(MJ.text(0.55))
                                .frame(width: 32, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Loc.t("naming.clear"))
                        .disabled(saving)
                    }
                }
                .padding(.horizontal, 13)
                .frame(height: 45)
                .background(MJ.isNight ? Color(red: 0.105, green: 0.12, blue: 0.19) : Color.white.opacity(0.065))
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(MJ.blue.opacity(0.38), lineWidth: 1)
                )

                HStack(spacing: 8) {
                    Image(systemName: "doc.badge.checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(MJ.blue)

                    VStack(alignment: .leading, spacing: 3) {
                        L("naming.final")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(MJ.text(0.5))

                        Text(preview ?? "…")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(MJ.text(0.9))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MJ.isNight ? Color(red: 0.115, green: 0.13, blue: 0.20) : Color.white.opacity(0.035))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if let m = message {
                Text(m)
                    .font(.system(size: 11, weight: .medium))

                    .foregroundColor(MJ.danger)

                    .frame(maxWidth: .infinity, alignment: .leading)

                    .fixedSize(horizontal: false, vertical: true)

            }

            HStack(spacing: 10) {

                Button(action: save) {

                    HStack(spacing: 7) {

                        if saving {

                            ProgressView()

                                .progressViewStyle(CircularProgressViewStyle(tint: .white))

                        }

                        Text(Loc.t(saving ? "settings.output.saving" : (message == nil ? "settings.output.save" : "naming.retry")))

                            .font(.system(size: 14, weight: .bold))

                            .lineLimit(1)

                            .minimumScaleFactor(0.8)

                    }

                }

                .buttonStyle(MJPrimaryButtonStyle(enabled: !saving))

                .disabled(saving)

                Button(action: onLater) {

                    L("settings.output.later")

                        .font(.system(size: 13, weight: .semibold))

                        .lineLimit(1)

                        .minimumScaleFactor(0.8)

                }

                .buttonStyle(MJSecondaryButtonStyle())

                .disabled(saving)

            }

        }

        .padding(18)

        .background(

            RoundedRectangle(cornerRadius: 24, style: .continuous)

                .fill(

                    LinearGradient(

                        gradient: Gradient(colors: [

                            (MJ.isNight ? Color(red: 0.045, green: 0.055, blue: 0.105) : Color(red: 0.085, green: 0.095, blue: 0.19)),

                            (MJ.isNight ? Color(red: 0.025, green: 0.035, blue: 0.078) : Color(red: 0.045, green: 0.055, blue: 0.125))

                        ]),

                        startPoint: .topLeading,

                        endPoint: .bottomTrailing

                    )

                )

                .shadow(color: Color.black.opacity(0.42), radius: 25, y: 10)

        )

        .overlay(

            RoundedRectangle(cornerRadius: 24, style: .continuous)

                .stroke(

                    LinearGradient(

                        gradient: Gradient(colors: [

                            MJ.blue.opacity(0.42),

                            MJ.violet.opacity(0.25),

                            Color.white.opacity(MJ.isNight ? 0.035 : 0.06)

                        ]),

                        startPoint: .topLeading,

                        endPoint: .bottomTrailing

                    ),

                    lineWidth: 1

                )

        )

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
        GeometryReader { geometry in
            ZStack {
                VStack(spacing: 12) {
            HStack(spacing: 10) {
                AnimatedWallpaperPreview(

                    outputURL: output.url,

                    fallback: thumbnail,

                    side: 104

                )

                VStack(alignment: .leading, spacing: 3) {
                    L("details.title")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(MJ.text())
                    Text(MJFormat.size(output.size))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(MJ.blue.opacity(0.95))
                }

                Spacer(minLength: 0)

                MJCircleButton(systemName: "xmark", action: onClose, label: Loc.t("common.close"))
            }

            Divider().overlay(Color.white.opacity(MJ.isNight ? 0.055 : 0.08))

            ScrollView(showsIndicators: false) {
                VStack(spacing: 7) {
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 5) {
                            L(row.key)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(MJ.text(0.52))

                            Text(row.value)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(MJ.text(0.94))
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(row.id == "f" ? MJ.blue.opacity(0.10) : (MJ.isNight ? Color(red: 0.11, green: 0.125, blue: 0.19) : Color.white.opacity(0.035)))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)

                                .stroke(row.id == "f" ? MJ.blue.opacity(0.18) : Color.white.opacity(MJ.isNight ? 0.06 : 0.045), lineWidth: 1)

                        )

                    }

                }

            }

            .frame(maxHeight: min(360, max(80, geometry.size.height - 190)))

        }

        .padding(17)

        .background(

            RoundedRectangle(cornerRadius: 24, style: .continuous)

                .fill(

                    LinearGradient(

                        gradient: Gradient(colors: [

                            (MJ.isNight ? Color(red: 0.045, green: 0.055, blue: 0.105) : Color(red: 0.085, green: 0.095, blue: 0.19)),

                            (MJ.isNight ? Color(red: 0.025, green: 0.035, blue: 0.078) : Color(red: 0.045, green: 0.055, blue: 0.125))

                        ]),

                        startPoint: .topLeading,

                        endPoint: .bottomTrailing

                    )

                )

                .shadow(color: Color.black.opacity(0.46), radius: 26, y: 10)

        )

        .overlay(

            RoundedRectangle(cornerRadius: 24, style: .continuous)

                .stroke(

                    LinearGradient(

                        gradient: Gradient(colors: [MJ.blue.opacity(0.34), MJ.violet.opacity(0.20), Color.white.opacity(MJ.isNight ? 0.035 : 0.06)]),

                        startPoint: .topLeading,

                        endPoint: .bottomTrailing

                    ),

                    lineWidth: 1

                )

        )

        .padding(.horizontal, 22)

        .frame(maxWidth: 440)
        .frame(maxHeight: max(120, geometry.size.height - 24))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }

    }


/// Dimmed backdrop + centred card with a soft transition.
struct MJOverlay<Content: View>: View {
    var dismiss: (() -> Void)? = nil
    let content: Content
    init(dismiss: (() -> Void)? = nil, @ViewBuilder content: () -> Content) { self.dismiss = dismiss; self.content = content() }
    var body: some View {
        ZStack {
            (MJ.isNight ? Color.black.opacity(0.64) : Color.black.opacity(0.55)).ignoresSafeArea()
                .onTapGesture { dismiss?() }
            content.transition(.scale(scale: 0.94).combined(with: .opacity))
        }
        .transition(.opacity)
    }
}
