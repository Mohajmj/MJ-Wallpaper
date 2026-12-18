import SwiftUI
import UniformTypeIdentifiers

enum RootSheet: Identifiable {
    case settings, library(initialTab: Int), photos, files, share(URL), outputFolder
    var id: String {
        switch self {
        case .settings: return "settings"
        case .library(let t): return "library-\(t)"
        case .photos: return "photos"
        case .files: return "files"
        case .share(let u): return "share-" + u.path
        case .outputFolder: return "output-folder"
        }
    }
}

enum RootAlert: Identifiable {
    case notice(Notice)
    case library(LibraryAlert)

    var id: String {
        switch self {
        case .notice(let notice): return "notice-" + notice.id.uuidString
        case .library(let alert): return "library-" + alert.id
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
    @Environment(\.colorScheme) private var systemColorScheme
    @StateObject private var job = ConversionJob()        // lives here so a running conversion is never lost
    @State private var sheet: RootSheet?
    @State private var rootAlert: RootAlert?
    @State private var libraryTab = 0
    @State private var detailsOutput: OutputFile?
    @State private var compactCreateVisible = false
    @State private var createButtonInitialY: CGFloat? = nil
    @State private var currentScrollOffset: CGFloat = 0
    @State private var createButtonInitialScrollOffset: CGFloat = 0
    @State private var showSourceChooser = false
    @State private var themeRefresh = false
    @Namespace private var createButtonNamespace

    private var namingItem: PendingWallpaper? {
        guard let id = job.namingID else { return nil }
        return store.pendingWallpapers.first { $0.id == id }
    }

    var body: some View {
        let _ = themeRefresh
        ZStack {
            MJBackground()

            VStack(spacing: 0) {
                header
                    .padding(.horizontal, 22)
                    .padding(.top, 12)
                    .padding(.bottom, 12)
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 22, pinnedViews: [.sectionHeaders]) {
                        hero
                        actions
                        statusPanel
                        Section {
                            LibraryView(
                                initialTab: 0,
                                onClose: {},
                                embedded: true,
                                embeddedTab: $libraryTab,
                                onRequestSave: { item in
                                    withAnimation(.easeInOut(duration: 0.25)) {
                                        job.namingID = item.id
                                    }
                                },
                                onRequestDetails: { output in
                                    detailsOutput = output
                                },
                                onRequestDelete: { item in
                                    rootAlert = .library(item)
                                }
                            )
                        } header: {
                            MJSegmented(items: [
                                .init(id: 0, title: Loc.t("home.wallpapers"), badge: store.outputs.count),
                                .init(id: 1, title: Loc.t("home.pending"), badge: store.pendingWallpapers.count)
                            ], selection: $libraryTab)
                                .padding(.horizontal, 0)
                                .padding(.top, 8)
                                .padding(.bottom, 10)
                                .frame(maxWidth: .infinity)
                                .background(MJ.isNight ? MJ.ink : Color(red: 0.035, green: 0.045, blue: 0.085))
                                .zIndex(2)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 12)
                    .padding(.bottom, 30)
                }
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y
                } action: { _, offset in
                    currentScrollOffset = offset
                    guard let initialY = createButtonInitialY else { return }
                    let position = initialY - (offset - createButtonInitialScrollOffset)
                    let threshold: CGFloat = compactCreateVisible ? 84 : 58
                    let shouldCompact = position < threshold
                    if shouldCompact != compactCreateVisible {
                        withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
                            compactCreateVisible = shouldCompact
                        }
                    }
                }
            }

            .coordinateSpace(name: "homeScroll")
            if showSourceChooser { sourceChooser.zIndex(9) }
            if let output = detailsOutput {
                MJOverlay(dismiss: {
                    withAnimation(.easeInOut(duration: 0.22)) { detailsOutput = nil }

                }) {

                    DetailsCard(

                        output: output,

                        thumbnail: store.meta(for: output)?.thumbnailFilename,

                        onClose: {

                            withAnimation(.easeInOut(duration: 0.22)) { detailsOutput = nil }

                        }

                    )

                    .environmentObject(store)

                }

                .zIndex(9.5)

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
        
        .animation(.easeInOut(duration: 0.25), value: namingItem?.id)
        // ONE sheet on the root: stacking several presentation modifiers on one view is unreliable on iOS 14/15.
        .sheet(item: $sheet) { item in sheetContent(item) }
        .alert(item: $rootAlert) { alert in
            switch alert {
            case .notice(let notice):
                return Alert(title: L("error.title"), message: Text(notice.message),
                             dismissButton: .default(L("common.ok")))
            case .library(let item):
                switch item {
                case .output(let output):
                    return Alert(title: L("common.confirm"), message: Text(output.url.lastPathComponent),
                                 primaryButton: .destructive(L("common.delete")) {
                                     withAnimation { store.deleteOutput(output) }
                                 },
                                 secondaryButton: .cancel(L("common.cancel")))
                case .pending(let pending):
                    return Alert(title: L("lib.pending.discard"), message: Text(pending.videoFilename),
                                 primaryButton: .destructive(L("common.delete")) {
                                     withAnimation { store.discardPending(pending) }
                                 },
                                 secondaryButton: .cancel(L("common.cancel")))
                }
            }
        }
        .onReceive(store.$notice) { n in
            guard let n = n else { return }
            DispatchQueue.main.async { rootAlert = .notice(n); store.notice = nil }
        }
        // If the waiting item was saved or removed elsewhere (e.g. from the library), drop the stale naming state.
        .onReceive(store.$pendingWallpapers) { items in
            if let id = job.namingID, !items.contains(where: { $0.id == id }), !job.running {
                DispatchQueue.main.async { if job.namingID == id { job.namingID = nil } }
            }
        }
        .onChange(of: systemColorScheme) { newValue in
            MJ.systemIsNight = newValue == .dark
            themeRefresh.toggle()
        }
        .onAppear {
            MJ.systemIsNight = systemColorScheme == .dark
            themeRefresh.toggle()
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
        case .library(let initialTab):
            LibraryView(

                initialTab: initialTab,

                onClose: { sheet = nil },

                onRequestDelete: { item in rootAlert = .library(item) }

            ).environmentObject(store)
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
        HStack(spacing: 12) {
            MJCircleButton(systemName: "gearshape.fill", action: { sheet = .settings }, label: Loc.t("tab.settings"))
            Spacer(minLength: 4)
            if compactCreateVisible {
                Button(action: startCreate) {
                    Image(systemName: "sparkles").font(.system(size: 16, weight: .semibold))
                        .foregroundColor(MJ.text())
                        .frame(width: 40, height: 40)
                        .background(MJ.accentDiagonal)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(job.running)
                .matchedGeometryEffect(id: "home-create-button", in: createButtonNamespace, isSource: compactCreateVisible)
                .transition(.scale(scale: 0.75).combined(with: .opacity))
            }
            MJShimmerLogo()
        }
    }
    private var sourceChooser: some View {
        MJOverlay(dismiss: { showSourceChooser = false }) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 19, style: .continuous)
                            .fill(MJ.accentDiagonal)
                        Image(systemName: "video.badge.plus")
                            .font(.system(size: 27, weight: .semibold))
                            .foregroundColor(MJ.text())
                    }
                    .frame(width: 58, height: 58)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.isArabic ? "اختيار الفيديو" : "Choose a video")
                            .font(.system(size: 21, weight: .bold))
                            .foregroundColor(MJ.text())
                        Text(store.isArabic ? "اختر مصدر الفيديو الذي تريد تحويله" : "Choose where to import your video from")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(MJ.text(0.58))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(spacing: 11) {
                    sourceOption(
                        "photo.on.rectangle.angled",
                        store.isArabic ? "مكتبة الصور" : "Photo Library",
                        store.isArabic ? "اختر فيديو من ألبوم الصور" : "Select a video from your library",
                        MJ.blue,
                        .photos
                    )
                    sourceOption(
                        "folder.fill",
                        store.isArabic ? "تطبيق الملفات" : "Files",
                        store.isArabic ? "اختر فيديو من الجهاز أو iCloud Drive" : "Browse this device or iCloud Drive",
                        MJ.violet,
                        .files
                    )
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showSourceChooser = false
                    }
                } label: {
                    Text(store.isArabic ? "إلغاء" : "Cancel")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(MJ.text(0.62))
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                }
                .buttonStyle(PlainButtonStyle())
            }
            .padding(22)
            .frame(maxWidth: 420)
            .background(
                RoundedRectangle(cornerRadius: 27, style: .continuous)
                    .fill(LinearGradient(
                        gradient: Gradient(colors: [
                            (MJ.isNight ? Color(red: 0.045, green: 0.055, blue: 0.105) : Color(red: 0.085, green: 0.10, blue: 0.19)),
                            (MJ.isNight ? Color(red: 0.025, green: 0.035, blue: 0.078) : Color(red: 0.045, green: 0.055, blue: 0.12))
                        ]),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 27, style: .continuous)
                    .stroke(
                        LinearGradient(
                            gradient: Gradient(colors: [
                                MJ.blue.opacity(0.48),

                                MJ.violet.opacity(0.22),

                                Color.white.opacity(MJ.isNight ? 0.035 : 0.06)

                            ]),

                            startPoint: .topLeading,

                            endPoint: .bottomTrailing

                        ),

                        lineWidth: 1

                    )

            )

            .shadow(color: MJ.blue.opacity(0.13), radius: 28, y: 12)

            .padding(.horizontal, 24)

        }

    }

    private func sourceOption(

        _ icon: String,

        _ title: String,

        _ subtitle: String,

        _ tint: Color,

        _ destination: RootSheet

    ) -> some View {

        Button {

            showSourceChooser = false

            DispatchQueue.main.async { sheet = destination }

        } label: {

            HStack(spacing: 13) {

                ZStack {

                    RoundedRectangle(cornerRadius: 15, style: .continuous)

                        .fill(tint.opacity(0.20))

                    Image(systemName: icon)

                        .font(.system(size: 21, weight: .semibold))

                        .foregroundColor(tint)

                }

                .frame(width: 49, height: 49)

                VStack(alignment: .leading, spacing: 5) {

                    Text(title)

                        .font(.system(size: 15, weight: .bold))

                        .foregroundColor(MJ.text())

                    Text(subtitle)

                        .font(.system(size: 11, weight: .medium))

                        .foregroundColor(MJ.text(0.53))

                        .fixedSize(horizontal: false, vertical: true)

                }

                Spacer(minLength: 4)

                Image(systemName: store.isArabic ? "chevron.left" : "chevron.right")

                    .font(.system(size: 12, weight: .bold))

                    .foregroundColor(MJ.text(0.42))

            }

            .padding(13)

            .background(MJ.isNight ? Color(red: 0.105, green: 0.12, blue: 0.19) : Color.white.opacity(0.045))

            .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))

            .overlay(

                RoundedRectangle(cornerRadius: 19, style: .continuous)

                    .stroke(Color.white.opacity(MJ.isNight ? 0.06 : 0.085), lineWidth: 1)

            )

            .contentShape(RoundedRectangle(cornerRadius: 19, style: .continuous))

        }

        .buttonStyle(PlainButtonStyle())

        .disabled(job.running)

    }

    private var hero: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(LinearGradient(gradient: Gradient(colors: [MJ.blue.opacity(MJ.isNight ? 0.16 : 0.24), MJ.violet.opacity(MJ.isNight ? 0.13 : 0.22), Color.white.opacity(MJ.isNight ? 0.015 : 0.03)]),
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .stroke(LinearGradient(gradient: Gradient(colors: [Color.white.opacity(MJ.isNight ? 0.14 : 0.26), Color.white.opacity(MJ.isNight ? 0.025 : 0.04)]),
                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            VStack(spacing: 16) {
                ZStack {
                    Circle().fill(MJ.blue.opacity(0.22)).frame(width: 96, height: 96).blur(radius: 18)
                    Image(systemName: "livephoto").font(.system(size: 58, weight: .light)).foregroundColor(MJ.text())
                        .shadow(color: MJ.blue.opacity(0.8), radius: 16)
                    Image(systemName: "play.fill").font(.system(size: 16, weight: .bold)).foregroundColor(MJ.text()).offset(x: 1)
                }
                L("home.tagline").font(.system(size: 23, weight: .bold, design: .rounded)).foregroundColor(MJ.text())
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                L("home.sub").font(.system(size: 13, weight: .medium)).foregroundColor(MJ.text(MJ.isNight ? 0.72 : 0.65))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 30).padding(.horizontal, 20)
        }
    }

    private var actions: some View {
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
        .matchedGeometryEffect(id: "home-create-button", in: createButtonNamespace, isSource: !compactCreateVisible)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.frame(in: .named("homeScroll")).minY
        } action: { position in
            if createButtonInitialY == nil {
                createButtonInitialY = position
                createButtonInitialScrollOffset = currentScrollOffset
            }
        }
    }
    @ViewBuilder private var statusPanel: some View {
        if job.running {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    L(job.stageKey).font(.system(size: 14, weight: .semibold)).foregroundColor(MJ.text())
                    Spacer()
                    Text("\(job.percent)%").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundColor(MJ.text(0.7))
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(MJ.isNight ? 0.08 : 0.12))
                        Capsule().fill(MJ.accent).frame(width: g.size.width * CGFloat(max(0, min(job.percent, 100))) / 100)
                    }
                }.frame(height: 9)
                Button { job.cancelRunning() } label: { L("create.cancel").font(.system(size: 13, weight: .semibold)).foregroundColor(MJ.text(0.7)) }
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
                Text(title).font(.system(size: 14, weight: .bold)).foregroundColor(MJ.text())
                Text(detail).font(.system(size: 12)).foregroundColor(MJ.text(MJ.isNight ? 0.72 : 0.65)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if let url = share {
                Button { sheet = .share(url) } label: {
                    Image(systemName: "square.and.arrow.up").foregroundColor(MJ.text(0.85)).frame(width: 32, height: 32)
                }
            }
            Button { withAnimation { job.dismissStatus() } } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundColor(MJ.text(0.5)).frame(width: 32, height: 32)
            }
        }
        .padding(16).mjCard().transition(.opacity)
    }

    // MARK: actions

    private func startCreate() {
        guard !job.running else { return }
        if store.outputFolderNeedsSelection { sheet = .outputFolder; return }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { showSourceChooser = true }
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
        guard !running else { return }
        guard !store.outputFolderNeedsSelection else {
            message = Loc.t("settings.output.missing")
            return
        }
        guard let template = store.templateURL() else {
            message = Loc.t("create.template.missing")
            return
        }
        guard VideoProbe.isSupported(video) else {
            message = EngineError.unsupportedFormat(video.pathExtension.lowercased()).localizedDescription
            return
        }

        let out = store.uniqueOutput("pending-" + UUID().uuidString)
        guard let operation = store.fileOperationCoordinator.beginOperation(
            kind: "conversion",
            protectedURLs: [video, out]
        ) else {
            message = Loc.t("pending.err.persist")
            return
        }

        running = true
        percent = 0
        message = nil
        saved = nil
        namingID = nil
        stageKey = "stage.analyze"
        cancel = CancelFlag()
        let flag = cancel
        let began = Date()
        bg.begin()

        DispatchQueue.global(qos: .userInitiated).async {
            let b = TendiesBuilder()
            b.isCancelled = { flag.value }
            var last = -1

            do {
                let r = try b.build(video: video, template: template, output: out) { p, _, key in
                    guard p != last else { return }
                    last = p
                    DispatchQueue.main.async {
                        self.percent = p
                        self.stageKey = key
                    }
                }

                let thumb = store.makeThumbnail(for: video, id: UUID().uuidString)

                DispatchQueue.main.async {
                    let id = store.enqueuePending(
                        file: out,
                        video: video,
                        report: r,
                        elapsed: Date().timeIntervalSince(began),
                        proposedName: "",
                        thumbnailFilename: thumb
                    )

                    operation.finish()
                    self.running = false
                    self.bg.end()

                    if let id = id {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            self.namingID = id
                        }
                        store.refreshStorageStats()
                    } else {
                        self.message = Loc.t("pending.err.persist")
                    }
                }
            } catch {
                let cancelled = (error as? EngineError)?.isCancelled ?? false
                try? FileManager.default.removeItem(at: out)
                store.logError("build \(video.lastPathComponent): \(error)")
                store.record(
                    video: video,
                    output: out,
                    ok: false,

                    report: nil,

                    elapsed: Date().timeIntervalSince(began),

                    cancelled: cancelled

                )

                operation.finish()

                DispatchQueue.main.async {

                    self.message = cancelled ? nil : error.localizedDescription

                    self.running = false

                    self.bg.end()

                }

            }

        }

    }
}

private struct MJShimmerLogo: View {
    @State private var shimmer = false

    var body: some View {
        HStack(spacing: 8) {
            Text("MJ")
                .font(.system(size: 16, weight: .black, design: .rounded))
                .foregroundColor(MJ.text())
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(MJ.accentDiagonal)

                        GeometryReader { geometry in
                            Rectangle()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            .white.opacity(0),
                                            .white.opacity(0.24),
                                            .white.opacity(0)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(width: 18)
                                .rotationEffect(.degrees(20))
                                .offset(x: shimmer ? geometry.size.width + 24 : -30)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                )

            Text("WALLPAPER")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .kerning(1.7)
                .foregroundColor(.white.opacity(0.88))
        }
        .onAppear {
            withAnimation(.linear(duration: 1.9).repeatForever(autoreverses: false)) {
                shimmer = true
            }
        }
    }
}
