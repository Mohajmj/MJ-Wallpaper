import SwiftUI
import UniformTypeIdentifiers

enum RootSheet: Identifiable {
    case settings, library, photos, files, share(URL), outputFolder
    var id: String {
        switch self {
        case .settings: return "settings"
        case .library: return "library"
        case .photos: return "photos"
        case .files: return "files"
        case .share(let u): return "share-" + u.path
        case .outputFolder: return "output-folder"
        }
    }
}

extension View {
    /// Blocks swipe-to-dismiss while work is running (iOS 15+); explicit buttons are disabled on every version.
    @ViewBuilder func lockDismiss(_ locked: Bool) -> some View {
        if #available(iOS 15.0, *) { self.interactiveDismissDisabled(locked) } else { self }
    }
}

// MARK: - Home

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var job = ConversionJob()        // lives here so a running conversion is never lost
    @State private var sheet: RootSheet?
    @State private var noticeMessage: Notice?

    private var namingItem: PendingWallpaper? {
        guard let id = job.namingID else { return nil }
        return store.pendingWallpapers.first { $0.id == id }
    }

    var body: some View {
        ZStack {
            MJBackground()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    header
                    hero
                    actions
                    statusPanel
                }
                .padding(.horizontal, 22)
                .padding(.top, 12)
                .padding(.bottom, 30)
            }

            if let item = namingItem {
                MJOverlay {
                    NamingCard(item: item,
                               onSaved: { result in
                                   withAnimation(.easeInOut(duration: 0.25)) { job.finishSaved(result) }
                               },
                               onLater: {
                                   withAnimation(.easeInOut(duration: 0.25)) { job.deferNaming() }
                               })
                    .environmentObject(store)
                }
                .zIndex(10)
            }
        }
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.25), value: namingItem?.id)
        // ONE sheet on the root: stacking several presentation modifiers on one view is unreliable on iOS 14/15.
        .sheet(item: $sheet) { item in sheetContent(item) }
        .alert(item: $noticeMessage) { n in
            Alert(title: L("error.title"), message: Text(n.message), dismissButton: .default(L("common.ok")))
        }
        .onReceive(store.$notice) { n in
            guard let n = n else { return }
            DispatchQueue.main.async { noticeMessage = n; store.notice = nil }
        }
        // If the waiting item was saved or removed elsewhere (e.g. from the library), drop the stale naming state.
        .onReceive(store.$pendingWallpapers) { items in
            if let id = job.namingID, !items.contains(where: { $0.id == id }), !job.running {
                DispatchQueue.main.async { if job.namingID == id { job.namingID = nil } }
            }
        }
        .onAppear {
            if store.outputFolderNeedsSelection {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    if sheet == nil && store.outputFolderNeedsSelection { sheet = .outputFolder }
                }
            }
        }
    }

    @ViewBuilder private func sheetContent(_ item: RootSheet) -> some View {
        switch item {
        case .settings:
            SettingsView(isBusy: job.running || job.namingID != nil).environmentObject(store)
        case .library:
            LibraryView(onClose: { sheet = nil }).environmentObject(store)
        case .photos:
            PhotoVideoPicker(
                selectionLimit: 1,
                onPick: { urls in
                    store.importVideos(urls, removeSources: true) { summary in
                        DispatchQueue.main.async {
                            if let video = summary.imported.first { job.start(video: video, store: store) }
                        }
                    }
                },
                onError: { store.logError("photo picker: \($0)"); store.notice = Notice(message: $0) },
                onFinish: { sheet = nil })
        case .files:
            VideoFilePicker(
                onPick: { urls in
                    sheet = nil
                    DispatchQueue.main.async {
                        store.importVideos(urls) { summary in
                            DispatchQueue.main.async {
                                if let video = summary.imported.first { job.start(video: video, store: store) }
                            }
                        }
                    }
                },
                onCancel: { sheet = nil })
        case .share(let u):
            ShareSheet(items: [u], scopeURLs: store.outputFolderForAccess().map { [$0] } ?? [])
        case .outputFolder:
            FolderPicker(
                onPick: { url in sheet = nil; DispatchQueue.main.async { store.setOutputFolder(url) } },
                onCancel: { sheet = nil })
        }
    }

    // MARK: pieces

    private var header: some View {
        HStack {
            MJCircleButton(systemName: "gearshape.fill", action: { sheet = .settings }, label: Loc.t("tab.settings"))
            Spacer()
            MJLogo()
        }
    }

    private var hero: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(LinearGradient(gradient: Gradient(colors: [MJ.blue.opacity(0.24), MJ.violet.opacity(0.22), Color.white.opacity(0.03)]),
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .stroke(LinearGradient(gradient: Gradient(colors: [Color.white.opacity(0.26), Color.white.opacity(0.04)]),
                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            VStack(spacing: 16) {
                ZStack {
                    Circle().fill(MJ.blue.opacity(0.22)).frame(width: 96, height: 96).blur(radius: 18)
                    Image(systemName: "livephoto").font(.system(size: 58, weight: .light)).foregroundColor(.white)
                        .shadow(color: MJ.blue.opacity(0.8), radius: 16)
                    Image(systemName: "play.fill").font(.system(size: 16, weight: .bold)).foregroundColor(.white).offset(x: 1)
                }
                L("home.tagline").font(.system(size: 23, weight: .bold, design: .rounded)).foregroundColor(.white)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                L("home.sub").font(.system(size: 13, weight: .medium)).foregroundColor(.white.opacity(0.65))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 30).padding(.horizontal, 20)
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button(action: startCreate) {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles").font(.system(size: 18, weight: .semibold))
                    L("home.create").font(.system(size: 17, weight: .bold))
                    Spacer()
                    Image(systemName: store.isArabic ? "arrow.left" : "arrow.right").font(.system(size: 14, weight: .bold))
                }
                .padding(.horizontal, 20)
            }
            .buttonStyle(MJPrimaryButtonStyle(enabled: !job.running))
            .disabled(job.running)

            Button { pickFromFiles() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder").font(.system(size: 13, weight: .semibold))
                    L("home.fromFiles").font(.system(size: 13, weight: .semibold))
                }.foregroundColor(.white.opacity(job.running ? 0.3 : 0.7))
            }
            .disabled(job.running)

            Button { sheet = .library } label: {
                HStack(spacing: 14) {
                    Image(systemName: "square.grid.2x2.fill").font(.system(size: 18))
                        .foregroundColor(.white).frame(width: 44, height: 44)
                        .background(MJ.violet.opacity(0.28)).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        L("home.library").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                        Text(libraryCaption).font(.system(size: 12)).foregroundColor(.white.opacity(0.55))
                    }
                    Spacer(minLength: 0)
                    if !store.pendingWallpapers.isEmpty {
                        Text("\(store.pendingWallpapers.count)").font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundColor(.white).padding(.horizontal, 9).padding(.vertical, 4)
                            .background(MJ.accent).clipShape(Capsule())
                    }
                    Image(systemName: store.isArabic ? "chevron.left" : "chevron.right")
                        .font(.system(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.4))
                }
                .padding(14).mjCard()
            }
            .buttonStyle(PlainButtonStyle())
        }
    }

    private var libraryCaption: String {
        store.outputs.isEmpty ? Loc.t("home.library.empty") : Loc.f("home.library.count", store.outputs.count)
    }

    @ViewBuilder private var statusPanel: some View {
        if job.running {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    L(job.stageKey).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                    Spacer()
                    Text("\(job.percent)%").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundColor(.white.opacity(0.7))
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule().fill(MJ.accent).frame(width: g.size.width * CGFloat(max(0, min(job.percent, 100))) / 100)
                    }
                }.frame(height: 9)
                Button { job.cancelRunning() } label: { L("create.cancel").font(.system(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.7)) }
            }
            .padding(16).mjCard().transition(.opacity)
        } else if let message = job.message {
            statusCard(icon: "exclamationmark.triangle.fill", tint: MJ.danger, title: Loc.t("home.failed"), detail: message, share: nil)
        } else if let saved = job.saved {
            statusCard(icon: "checkmark.circle.fill", tint: MJ.success, title: Loc.t("home.saved"), detail: saved.finalName, share: saved.shareURL)
        }
    }

    private func statusCard(icon: String, tint: Color, title: String, detail: String, share: URL?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 22)).foregroundColor(tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                Text(detail).font(.system(size: 12)).foregroundColor(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let url = share {
                Button { sheet = .share(url) } label: {
                    Image(systemName: "square.and.arrow.up").foregroundColor(.white.opacity(0.85)).frame(width: 32, height: 32)
                }
            }
            Button { withAnimation { job.dismissStatus() } } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundColor(.white.opacity(0.5)).frame(width: 32, height: 32)
            }
        }
        .padding(16).mjCard().transition(.opacity)
    }

    // MARK: actions

    private func startCreate() {
        if store.outputFolderNeedsSelection { sheet = .outputFolder; return }
        sheet = .photos
    }

    private func pickFromFiles() {
        if store.outputFolderNeedsSelection { sheet = .outputFolder; return }
        sheet = .files
    }
}

// MARK: - Conversion job

final class CancelFlag {
    private let lock = NSLock()
    private var flag = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return flag }
        set { lock.lock(); flag = newValue; lock.unlock() }
    }
}

/// Keeps the conversion alive for a short while if the user leaves the app, and keeps the screen awake meanwhile.
private final class BackgroundGuard {
    private var id = UIBackgroundTaskIdentifier.invalid
    func begin() {
        UIApplication.shared.isIdleTimerDisabled = true
        id = UIApplication.shared.beginBackgroundTask(withName: "mj.convert") { [weak self] in self?.end() }
    }
    func end() {
        UIApplication.shared.isIdleTimerDisabled = false
        if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid }
    }
}

final class ConversionJob: ObservableObject {
    @Published var running = false
    @Published var percent = 0
    @Published var stageKey = "stage.analyze"
    @Published var message: String?           // failure text
    /// Queue id of the finished conversion that is waiting for a name (drives the naming card).
    @Published var namingID: String?
    @Published var saved: DeliveryResult?     // last successful save, shown on the home screen
    private var cancel = CancelFlag()
    private let bg = BackgroundGuard()

    func cancelRunning() { cancel.value = true }
    func dismissStatus() { message = nil; saved = nil }
    func deferNaming() { namingID = nil }     // the item stays in the persistent "waiting to be saved" list
    func finishSaved(_ result: DeliveryResult) { namingID = nil; saved = result; message = nil }

    func start(video: URL, store: AppStore) {
        guard !running else { return }                 // ignore double taps: no overlapping conversions
        guard !store.outputFolderNeedsSelection else { message = Loc.t("settings.output.missing"); return }
        guard let template = store.templateURL() else { message = Loc.t("create.template.missing"); return }
        guard VideoProbe.isSupported(video) else {
            message = EngineError.unsupportedFormat(video.pathExtension.lowercased()).localizedDescription; return
        }
        let out = store.uniqueOutput("pending-" + UUID().uuidString)
        running = true; percent = 0; message = nil; saved = nil; namingID = nil
        stageKey = "stage.analyze"
        cancel = CancelFlag(); let flag = cancel
        let began = Date()
        bg.begin()
        DispatchQueue.global(qos: .userInitiated).async {
            let b = TendiesBuilder()
            b.isCancelled = { flag.value }
            var last = -1
            do {
                let r = try b.build(video: video, template: template, output: out) { p, _, key in
                    guard p != last else { return }                // throttle UI updates
                    last = p
                    DispatchQueue.main.async { self.percent = p; self.stageKey = key }
                }
                // Thumbnail is an independent extra step: it never changes the .tendies file and may fail silently.
                let thumb = store.makeThumbnail(for: video, id: UUID().uuidString)
                DispatchQueue.main.async {
                    let id = store.enqueuePending(file: out, video: video, report: r,
                                                  elapsed: Date().timeIntervalSince(began),
                                                  proposedName: "", thumbnailFilename: thumb)
                    self.running = false
                    self.bg.end()
                    if let id = id {
                        withAnimation(.easeInOut(duration: 0.25)) { self.namingID = id }
                        store.refreshStorageStats()
                    } else {
                        self.message = Loc.t("pending.err.persist")
                    }
                }
            } catch {
                let cancelled = (error as? EngineError)?.isCancelled ?? false
                try? FileManager.default.removeItem(at: out)
                store.logError("build \(video.lastPathComponent): \(error)")
                store.record(video: video, output: out, ok: false, report: nil, elapsed: Date().timeIntervalSince(began), cancelled: cancelled)
                DispatchQueue.main.async {
                    self.message = cancelled ? nil : error.localizedDescription
                    self.running = false
                    self.bg.end()
                }
            }
        }
    }
}
