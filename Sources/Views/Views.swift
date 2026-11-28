import SwiftUI
import UniformTypeIdentifiers

private func T(_ k: String) -> Text { Text(Loc.t(k)) }

enum RootSheet: Identifiable {
    case settings, create(URL?), photos, files, share(URL), outputFolder, outputName
    var id: String {
        switch self {
        case .settings: return "settings"
        case .create(let u): return "create-" + (u?.path ?? "")
        case .photos: return "photos"
        case .files: return "files"
        case .share(let u): return "share-" + u.path
        case .outputFolder: return "output-folder"
        case .outputName: return "output-name"
        }
    }
}

enum RootAlert: Identifiable {
    case notice(Notice), delete(URL)
    var id: String {
        switch self {
        case .notice(let n): return "notice-" + n.id.uuidString
        case .delete(let u): return "delete-" + u.path
        }
    }
}

extension View {
    /// Blocks swipe-to-dismiss while work is running (iOS 15+); the Close button is disabled on every version.
    @ViewBuilder func lockDismiss(_ locked: Bool) -> some View {
        if #available(iOS 15.0, *) { self.interactiveDismissDisabled(locked) } else { self }
    }
}

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var job = ConversionJob()        // lives here so closing the Create sheet never loses a running conversion
    @State private var sheet: RootSheet?
    @State private var alert: RootAlert?

    private let ink = Color(red: 0.035, green: 0.045, blue: 0.105)
    private let blue = Color(red: 0.22, green: 0.48, blue: 1.0)
    private let violet = Color(red: 0.58, green: 0.30, blue: 0.98)

    var body: some View {
        ZStack {
            LinearGradient(gradient: Gradient(colors: [ink, Color(red: 0.075, green: 0.055, blue: 0.17), ink]), startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            Circle().fill(violet.opacity(0.20)).frame(width: 250, height: 250).blur(radius: 75).offset(x: store.isArabic ? 150 : -150, y: -260)
            Circle().fill(blue.opacity(0.16)).frame(width: 220, height: 220).blur(radius: 70).offset(x: store.isArabic ? -160 : 160, y: 250)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 25) {
                    header
                    hero
                    createButton
                    progressPanel
                    recentSection
                }
                .padding(.horizontal, 22)
                .padding(.top, 12)
                .padding(.bottom, 30)
            }
        }
        .preferredColorScheme(.dark)
        // ONE sheet + ONE alert on the root: stacking several .sheet/.fileImporter/.alert modifiers on the same
        // view makes all but the last silently fail to present on iOS 14/15. (.id(language) removed: it dismissed
        // open sheets whenever the language was changed; every view observes the store, so strings still refresh.)
        .sheet(item: $sheet) { item in sheetContent(item) }
        .alert(item: $alert) { (a: RootAlert) -> Alert in
            switch a {
            case .notice(let n):
                return Alert(title: T("error.title"), message: Text(n.message), dismissButton: .default(T("common.ok")))
            case .delete(let u):
                return Alert(title: T("common.confirm"), message: Text(u.lastPathComponent),
                             primaryButton: .destructive(T("common.delete")) { store.delete(u) },
                             secondaryButton: .cancel(T("common.cancel")))
            }
        }
        .onReceive(store.$notice) { n in
            guard let n = n else { return }
            DispatchQueue.main.async { alert = .notice(n); store.notice = nil }
        }

        .onReceive(job.$awaitingOutputName) { waiting in
            DispatchQueue.main.async {
                if waiting {
                    sheet = .outputName
                } else if let current = sheet, case .outputName = current {
                    sheet = nil
                }
            }
        }

        .onAppear {
            if store.outputFolderNeedsSelection {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    if sheet == nil && store.outputFolderNeedsSelection {
                        sheet = .outputFolder
                    }
                }
            }
        }
    }

    @ViewBuilder private func sheetContent(_ item: RootSheet) -> some View {
        switch item {
        case .settings:
            SettingsView(onChooseOutputFolder: { sheet = .outputFolder }).environmentObject(store)
        case .create(let v):
            CreateView(job: job, initialVideo: v).environmentObject(store)
        case .photos:
            PhotoVideoPicker(
                selectionLimit: 1,
                onPick: { urls in
                    store.importVideos(urls, removeSources: true) { summary in
                        DispatchQueue.main.async {
                            if let video = summary.imported.first {
                                job.start(video: video, name: "", store: store)
                            }
                        }
                    }
                },
                onError: { store.logError("photo picker: \\($0)"); store.notice = Notice(message: $0) },
                onFinish: { sheet = nil })
        case .files:
            VideoFilePicker(onPick: { urls in sheet = nil; DispatchQueue.main.async { store.importVideos(urls) } }, onCancel: { sheet = nil })
        case .share(let u):
            ShareSheet(items: [u])
        case .outputFolder:
            FolderPicker(
                onPick: { url in
                    sheet = nil
                    DispatchQueue.main.async { store.setOutputFolder(url) }
                },
                onCancel: { sheet = nil }
            )
        case .outputName:
            OutputNameView(job: job)
                }
    }

    private var header: some View {
        HStack {
            Button { sheet = .settings } label: {
                Image(systemName: "gearshape.fill").font(.system(size: 17, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 44, height: 44).background(Color.white.opacity(0.09)).overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 1)).clipShape(Circle())
            }
            .accessibilityLabel(Text(Loc.t("tab.settings")))
            Spacer()
            HStack(spacing: 7) {
                Text("MJ").font(.system(size: 19, weight: .black, design: .rounded)).foregroundColor(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6).background(LinearGradient(colors: [blue, violet], startPoint: .topLeading, endPoint: .bottomTrailing)).cornerRadius(10)
                Text("WALLPAPER").font(.system(size: 13, weight: .bold, design: .rounded)).kerning(2.2).foregroundColor(.white.opacity(0.88))
            }
        }
    }

    private var hero: some View {
        VStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 34).fill(LinearGradient(colors: [blue.opacity(0.25), violet.opacity(0.23), Color.white.opacity(0.035)], startPoint: .topLeading, endPoint: .bottomTrailing))
                RoundedRectangle(cornerRadius: 34).stroke(LinearGradient(colors: [Color.white.opacity(0.28), Color.white.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                VStack(spacing: 12) {
                    ZStack {
                        Circle().fill(blue.opacity(0.22)).frame(width: 108, height: 108).blur(radius: 18)
                        Image(systemName: "livephoto").font(.system(size: 66, weight: .light)).foregroundColor(.white).shadow(color: blue.opacity(0.85), radius: 18)
                        Image(systemName: "play.fill").font(.system(size: 18, weight: .bold)).foregroundColor(.white).offset(x: 1)
                    }
                    Text("MJ-Wallpaper").font(.system(size: 27, weight: .bold, design: .rounded)).foregroundColor(.white)
                    Text(store.isArabic ? "حوّل فيديوهاتك إلى خلفيات متحركة للآيفون" : "Turn your videos into animated iPhone wallpapers")
                        .font(.system(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.72)).multilineTextAlignment(.center).lineLimit(2)
                }.padding(.vertical, 28).padding(.horizontal, 18)
            }
            .frame(height: 235)
        }
        .padding(.top, 13)
    }

    private var createButton: some View {
        Button { sheet = .photos } label: {
            HStack(spacing: 13) {
                Image(systemName: "sparkles").font(.system(size: 19, weight: .semibold))
                Text(store.isArabic ? "إنشاء خلفية جديدة" : "Create New Wallpaper").font(.system(size: 17, weight: .bold))
                Spacer()
                Image(systemName: store.isArabic ? "arrow.left" : "arrow.right").font(.system(size: 15, weight: .bold))
            }
            .foregroundColor(.white).padding(.horizontal, 20).frame(height: 62)
            .background(LinearGradient(colors: [blue, violet], startPoint: .leading, endPoint: .trailing))
            .cornerRadius(20).shadow(color: blue.opacity(0.32), radius: 18, y: 8)
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var progressPanel: some View {
        Group {
            if job.running || job.message != nil || job.awaitingOutputName {
                VStack(alignment: .leading, spacing: 10) {
                    Text(job.running ? Loc.t(job.stageKey) : (store.isArabic ? "تعذر إنشاء الخلفية" : "Wallpaper creation failed"))
                        .font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                    if job.running {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.12))
                                Capsule().fill(LinearGradient(colors: [blue, violet], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: g.size.width * CGFloat(max(0, min(job.percent, 100))) / 100)
                            }
                        }.frame(height: 9)
                        Text("\(job.percent)%").font(.caption).foregroundColor(.white.opacity(0.7))
                    } else if job.awaitingOutputName {
                        Button {
                            sheet = .outputName
                        } label: {
                            Text(job.saving
                                 ? (store.isArabic ? "جارٍ الحفظ..." : "Saving...")
                                 : (store.isArabic ? "متابعة تسمية وحفظ الخلفية" : "Continue naming and saving"))
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white)
                        }.disabled(job.saving)
                    } else if let message = job.message {
                        Text(message).font(.caption).foregroundColor(.red.opacity(0.9))
                    }
                }.padding(16).background(Color.white.opacity(0.065)).cornerRadius(18)
            }
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(store.isArabic ? "الخلفيات الناتجة" : "CREATED WALLPAPERS")
                    .font(.system(size: 11, weight: .bold)).kerning(1.8)
                    .foregroundColor(.white.opacity(0.55))
                Spacer()
                Text("\\(store.outputs.count)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(.white.opacity(0.55))
            }
            if store.outputs.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 25)).foregroundColor(violet)
                    Text(store.isArabic ? "الخلفيات التي تنشئها ستظهر هنا" : "Your created wallpapers will appear here")
                        .font(.system(size: 13)).foregroundColor(.white.opacity(0.55))
                    Spacer(minLength: 0)
                }.padding(17).frame(maxWidth: .infinity)
                    .background(Color.white.opacity(0.045)).cornerRadius(18)
            } else {
                ForEach(Array(store.outputs.prefix(6))) { output in
                    HStack(spacing: 12) {
                        Image(systemName: "livephoto").font(.system(size: 21))
                            .foregroundColor(.white).frame(width: 46, height: 46)
                            .background(violet.opacity(0.22)).cornerRadius(13)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(output.url.lastPathComponent)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white).lineLimit(1)
                            Text(String(format: "%.2f MB", Double(output.size) / 1_048_576))
                                .font(.system(size: 10)).foregroundColor(.white.opacity(0.5))
                        }
                        Spacer()
                        Button { sheet = .share(output.url) } label: {
                            Image(systemName: "square.and.arrow.up").foregroundColor(.white.opacity(0.8))
                        }.buttonStyle(BorderlessButtonStyle())
                    }.padding(12).background(Color.white.opacity(0.055)).cornerRadius(16)
                    .contextMenu {
                        Button { sheet = .share(output.url) } label: {
                            Label(store.isArabic ? "مشاركة" : "Share", systemImage: "square.and.arrow.up")
                        }
                        Button { alert = .delete(output.url) } label: {
                            Label(store.isArabic ? "حذف" : "Delete", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }

}

func infoRows(_ i: VideoInfo) -> [(String, String)] {
    [("info.name", i.name), ("info.duration", String(format: "%.2f s", i.duration)),
     ("info.resolution", "\(i.width) × \(i.height)"), ("info.fps", String(format: "%.2f FPS", i.fps)),
     ("info.size", String(format: "%.2f MB", Double(i.sizeBytes) / 1_048_576))]
}

// MARK: - Library

enum LibrarySheet: Identifiable {
    case photos, files, info(URL), share(URL), pendingName(PendingWallpaper)
    var id: String {
        switch self {
        case .photos: return "photos"
        case .files: return "files"
        case .info(let u): return "info-" + u.path
        case .share(let u): return "share-" + u.path
        case .pendingName(let item): return "pending-" + item.id
        }
    }
}

struct PendingDelete: Identifiable {
    let url: URL
    var id: String { url.path }
}

struct LibraryView: View {
    @EnvironmentObject var store: AppStore
    @State private var mode = 0                     // 0 = videos, 1 = finished wallpapers
    @State private var sheet: LibrarySheet?
    @State private var pendingDelete: PendingDelete?

    var body: some View {
        Group {
            VStack(spacing: 0) {
                Picker("", selection: $mode) { T("lib.videos").tag(0); T("lib.wallpapers").tag(1); T("lib.pending").tag(2) }
                    .pickerStyle(SegmentedPickerStyle()).padding([.horizontal, .top])
                if mode == 0 { videosList } else if mode == 1 { wallpapersList } else { pendingList }
            }
            .navigationTitle(Loc.t("tab.library"))
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { sheet = .photos } label: { Label(Loc.t("lib.photos"), systemImage: "photo") }
                        Button { sheet = .files } label: { Label(Loc.t("lib.files"), systemImage: "folder") }
                    } label: { Image(systemName: "plus.circle.fill") }
                }
            }
            // ONE presentation modifier for every sheet: stacking several .sheet/.fileImporter modifiers on
            // the same view is unreliable on iOS 14/15 (only the last one presents).
            .sheet(item: $sheet) { item in sheetContent(item) }
            .alert(item: $pendingDelete) { p in
                Alert(title: T("common.confirm"), message: Text(p.url.lastPathComponent),
                      primaryButton: .destructive(T("common.delete")) { store.delete(p.url) },
                      secondaryButton: .cancel(T("common.cancel")))
            }
        }
    }

    @ViewBuilder private func sheetContent(_ item: LibrarySheet) -> some View {
        switch item {
        case .photos:
            PhotoVideoPicker(
                onPick: { store.importVideos($0, removeSources: true) },
                onError: { store.logError("photo picker: \($0)"); store.notice = Notice(message: $0) },
                onFinish: { sheet = nil })
        case .files:
            VideoFilePicker(
                onPick: { urls in sheet = nil; DispatchQueue.main.async { store.importVideos(urls) } },
                onCancel: { sheet = nil })
        case .info(let u):
            VideoInfoSheet(name: u.lastPathComponent, info: store.infos[u.path])
        case .share(let u):
            ShareSheet(items: [u])
        case .pendingName(let item):
            PendingOutputNameView(item: item).environmentObject(store)
        }
    }

    private var videosList: some View {
        Group {
            if store.videos.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "video.badge.plus").font(.system(size: 48)).foregroundColor(.secondary)
                    T("lib.empty").multilineTextAlignment(.center).foregroundColor(.secondary)
                }.padding().frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(store.videos, id: \.self) { v in
                        Button { sheet = .info(v) } label: {
                            HStack {
                                Image(systemName: "film")
                                VStack(alignment: .leading) {
                                    Text(v.lastPathComponent).lineLimit(1)
                                    if let i = store.infos[v.path] {
                                        Text(String(format: "%.1fs • %dx%d", i.duration, i.width, i.height)).font(.caption).foregroundColor(.secondary)
                                    } else if !VideoProbe.isSupported(v) {
                                        T("lib.unsupported").font(.caption).foregroundColor(.red)
                                    }
                                }
                            }
                        }.foregroundColor(.primary)
                    }.onDelete { idx in if let i = idx.first { pendingDelete = PendingDelete(url: store.videos[i]) } }
                }.listStyle(InsetGroupedListStyle())
            }
        }
    }

    private var wallpapersList: some View {
        Group {
            if store.outputs.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "sparkles.rectangle.stack").font(.system(size: 48)).foregroundColor(.secondary)
                    T("lib.wallpapers.empty").multilineTextAlignment(.center).foregroundColor(.secondary)
                }.padding().frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(store.outputs) { o in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(o.url.lastPathComponent).lineLimit(1)
                                Text(String(format: "%.2f MB", Double(o.size) / 1_048_576)).font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Button { sheet = .share(o.url) } label: { Image(systemName: "square.and.arrow.up") }
                                .buttonStyle(BorderlessButtonStyle())
                        }
                    }.onDelete { idx in if let i = idx.first { pendingDelete = PendingDelete(url: store.outputs[i].url) } }
                }.listStyle(InsetGroupedListStyle())
            }
        }
    }


    private var pendingList: some View {

        Group {

            if store.pendingWallpapers.isEmpty {

                VStack(spacing: 12) {

                    Image(systemName: "clock.arrow.circlepath")

                        .font(.system(size: 46)).foregroundColor(.secondary)

                    T("lib.pending.empty").multilineTextAlignment(.center)

                        .foregroundColor(.secondary)

                }.padding().frame(maxHeight: .infinity)

            } else {

                List {

                    ForEach(store.pendingWallpapers) { item in

                        Button {

                            sheet = .pendingName(item)

                        } label: {

                            HStack(spacing: 12) {

                                Image(systemName: "sparkles.rectangle.stack")

                                    .font(.title2).foregroundColor(.blue)

                                VStack(alignment: .leading, spacing: 4) {

                                    Text(item.proposedName.isEmpty

                                         ? item.videoFilename : item.proposedName)

                                        .lineLimit(1)

                                    Text(item.videoFilename)

                                        .font(.caption).foregroundColor(.secondary)

                                        .lineLimit(1)

                                    Text(item.createdAt, style: .date)

                                        .font(.caption2).foregroundColor(.secondary)

                                }

                                Spacer()

                                Image(systemName: "chevron.forward")

                                    .font(.caption).foregroundColor(.secondary)

                            }

                        }.foregroundColor(.primary)

                    }

                }.listStyle(InsetGroupedListStyle())

            }

        }

    }


}

struct VideoInfoSheet: View {
    let name: String
    let info: VideoInfo?
    var body: some View {
        NavigationView {
            List {
                if let i = info {
                    ForEach(infoRows(i), id: \.0) { r in HStack { T(r.0); Spacer(); Text(r.1).foregroundColor(.secondary) } }
                } else {
                    Text(name)
                    T("lib.unsupported").foregroundColor(.red)
                }
            }.navigationTitle(Loc.t("lib.info"))
        }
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
    @Published var saving = false
    @Published var awaitingOutputName = false
    @Published var proposedOutputName = ""
    private var pendingFile: URL?
    private var pendingVideo: URL?
    private var pendingReport: BuildReport?
    private var pendingBegan: Date?
    private var pendingStore: AppStore?
    private var pendingQueueID: String?
    @Published var percent = 0
    @Published var stageKey = "stage.analyze"
    @Published var result: BuildReport?
    @Published var resultURL: URL?
    @Published var message: String?          // error or warning text
    private var cancel = CancelFlag()
    private let bg = BackgroundGuard()

    func cancelRunning() { cancel.value = true }

    func start(video: URL, name: String, store: AppStore) {
        guard !running && !saving && !awaitingOutputName else { return }
        guard !store.outputFolderNeedsSelection else {
            message = Loc.t("settings.output.missing")
            return
        }                         // ignore double taps: no overlapping conversions
        guard let template = store.templateURL() else { message = Loc.t("create.template.missing"); return }
        guard VideoProbe.isSupported(video) else {
            message = EngineError.unsupportedFormat(video.pathExtension.lowercased()).localizedDescription; return
        }
        let out = store.uniqueOutput("pending-" + UUID().uuidString)
        running = true; percent = 0; result = nil; resultURL = nil; message = nil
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
                DispatchQueue.main.async {
                    self.pendingQueueID = store.enqueuePending(
                        file: out, video: video, report: r,
                        elapsed: Date().timeIntervalSince(began),
                        proposedName: name
                    )
                    self.pendingFile = out
                    self.pendingVideo = video
                    self.pendingReport = r
                    self.pendingBegan = began
                    self.pendingStore = store
                    self.proposedOutputName = name
                    self.awaitingOutputName = true
                    self.running = false
                    self.bg.end()
                }
            } catch {
                let cancelled = (error as? EngineError)?.isCancelled ?? false
                try? FileManager.default.removeItem(at: out)
                store.logError("build \(video.lastPathComponent): \(error)")
                store.record(video: video, output: out, ok: false, report: nil, elapsed: Date().timeIntervalSince(began), cancelled: cancelled)
                DispatchQueue.main.async {
                    self.message = error.localizedDescription
                    self.running = false
                    self.bg.end()
                }
            }
        }
    }
    func savePendingOutput(named requestedName: String) {
        guard awaitingOutputName, !saving,
              let file = pendingFile,
              let video = pendingVideo,
              let report = pendingReport,
              let began = pendingBegan,
              let store = pendingStore else { return }

        saving = true
        message = nil
        bg.begin()
        DispatchQueue.global(qos: .userInitiated).async {
            let delivery = store.deliver(
                file,
                named: requestedName,
                fallbackName: video.deletingPathExtension().lastPathComponent
            )
            if let failure = delivery.message {
                store.logError("named delivery failed for \(video.lastPathComponent): \(failure)")
                DispatchQueue.main.async {
                    self.message = failure
                    self.saving = false
                    self.bg.end()
                }
                return
            }

            var completedReport = report
            completedReport.outputPath = delivery.shareURL.path

            if let queueID = self.pendingQueueID {

                store.removePending(queueID)

            }

            store.record(

                video: video,

                output: delivery.shareURL,

                ok: true,

                report: completedReport,

                elapsed: Date().timeIntervalSince(began)

            )
            DispatchQueue.main.async {
                self.result = completedReport
                self.resultURL = delivery.shareURL
                self.message = nil
                self.pendingFile = nil
                self.pendingVideo = nil
                self.pendingReport = nil
                self.pendingBegan = nil
                self.pendingStore = nil
                self.pendingQueueID = nil
                self.awaitingOutputName = false
                self.saving = false
                self.bg.end()
            }
        }
    }


    func deferPendingOutput() {

        guard !saving else { return }

        pendingFile = nil

        pendingVideo = nil

        pendingReport = nil

        pendingBegan = nil

        pendingStore = nil

        pendingQueueID = nil

        awaitingOutputName = false

        message = nil

    }


}

struct OutputNameView: View {
    @ObservedObject var job: ConversionJob
    @Environment(\.presentationMode) private var presentation
    @State private var name: String

    init(job: ConversionJob) {
        _job = ObservedObject(wrappedValue: job)
        _name = State(initialValue: job.proposedOutputName)
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text(Loc.t("settings.output.name"))) {
                    TextField(
         Loc.t("settings.output.name.placeholder"),

                        text: $name

                    )

                    .disableAutocorrection(true)

                    .disabled(job.saving)

                }

                if let message = job.message {

                    Section {

                        Text(message).foregroundColor(.red)

                    }

                }

                Section {

                    Button {

                        job.savePendingOutput(named: name)

                    } label: {

                        HStack {

                            Spacer()

                            Text(job.saving

                                 ? Loc.t("settings.output.saving")

                                 : Loc.t("settings.output.save"))

                            Spacer()

                        }

                    }

                    .disabled(job.saving)

                    Button {

                        job.deferPendingOutput()

                    } label: {

                        HStack {

                            Spacer()

                            Text(Loc.t("settings.output.later"))

                            Spacer()

                        }

                    }

                    .disabled(job.saving)

                }

            }

            .navigationTitle(Loc.t("settings.output.name.title"))

            .toolbar {

                ToolbarItem(placement: .navigationBarLeading) {

                    Button(Loc.t("common.close")) {

                        job.deferPendingOutput()

                        presentation.wrappedValue.dismiss()

                    }.disabled(job.saving)

                }

            }

        }

        .navigationViewStyle(StackNavigationViewStyle())

        .lockDismiss(job.saving)

    }

}



struct PendingOutputNameView: View {

    @EnvironmentObject var store: AppStore

    @Environment(\.presentationMode) private var presentation

    let item: PendingWallpaper

    @State private var name: String

    @State private var saving = false

    @State private var message: String?

    init(item: PendingWallpaper) {

        self.item = item

        _name = State(initialValue: item.proposedName)

    }

    var body: some View {

        NavigationView {

            Form {

                Section(header: Text(Loc.t("settings.output.name"))) {

                    TextField(Loc.t("settings.output.name.placeholder"), text: $name)

                        .disableAutocorrection(true)

                        .disabled(saving)

                }

                if let message = message {

                    Section { Text(message).foregroundColor(.red) }

                }

                Section {

                    Button {

                        store.updatePendingName(item.id, name: name)

                        saving = true

                        message = nil

                        DispatchQueue.global(qos: .userInitiated).async {

                            let source = store.pendingFile(item)

                            let video = store.pendingVideo(item)

                            let delivery = store.deliver(

                                source, named: name,

                                fallbackName: item.videoFilename

                                    .replacingOccurrences(of: "\\.[^.]+$", with: "", options: .regularExpression)

                            )

                            if let failure = delivery.message {

                                DispatchQueue.main.async {

                                    message = failure

                                    saving = false

                                }

                                return

                            }

                            var report = item.report

                            report.outputPath = delivery.shareURL.path

                            store.record(video: video, output: delivery.shareURL,

                                         ok: true, report: report, elapsed: item.elapsed)

                            store.removePending(item.id)

                            DispatchQueue.main.async {

                                saving = false

                                presentation.wrappedValue.dismiss()

                            }

                        }

                    } label: {

                        HStack {

                            Spacer()

                            Text(saving ? Loc.t("settings.output.saving")

                                        : Loc.t("settings.output.save"))

                            Spacer()

                        }

                    }.disabled(saving)

                }

            }

            .navigationTitle(Loc.t("settings.output.pending.title"))

            .toolbar {

                ToolbarItem(placement: .navigationBarLeading) {

                    Button(Loc.t("common.close")) {

                        presentation.wrappedValue.dismiss()

                    }.disabled(saving)

                }

            }

        }

        .navigationViewStyle(StackNavigationViewStyle())

        .lockDismiss(saving)

    }

}

struct CreateView: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var job: ConversionJob
    @Environment(\.presentationMode) private var presentation
    @State private var selected: URL?
    @State private var name = ""
    @State private var share = false

    init(job: ConversionJob, initialVideo: URL? = nil) {
        _job = ObservedObject(wrappedValue: job)
        _selected = State(initialValue: initialVideo)
    }

    private var convertible: [URL] { store.videos.filter(VideoProbe.isSupported) }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Picker(Loc.t("create.select"), selection: $selected) {
                        Text("—").tag(URL?.none)
                        ForEach(convertible, id: \.self) { Text($0.lastPathComponent).tag(URL?.some($0)) }
                    }.disabled(job.running)
                    if let s = selected, let i = store.infos[s.path] {
                        ForEach(infoRows(i), id: \.0) { r in HStack { T(r.0); Spacer(); Text(r.1).foregroundColor(.secondary) } }
                    }
                }
                Section {
                    TextField(Loc.t("create.name"), text: $name).disableAutocorrection(true).disabled(job.running)
                }
                Section {
                    if job.running {
                        VStack(alignment: .leading, spacing: 8) {
                            T(job.stageKey).font(.subheadline)
                            GeometryReader { geo in
    ZStack(alignment: .leading) {
        Capsule().fill(Color.white.opacity(0.10))
        Capsule().fill(LinearGradient(
            gradient: Gradient(colors: [
                Color(red: 0.22, green: 0.48, blue: 1.0),
                Color(red: 0.58, green: 0.30, blue: 0.98)
            ]),
            startPoint: .leading, endPoint: .trailing
        )).frame(width: geo.size.width * CGFloat(max(0, min(job.percent, 100))) / 100)
    }
}.frame(height: 9)
                            Text("\(job.percent)%").font(.caption).foregroundColor(.secondary)
                        }
                        Button { job.cancelRunning() } label: { T("create.cancel") }
                    } else {
                        Button {
                            if let v = selected { job.start(video: v, name: name, store: store) }
                        } label: { HStack { Spacer(); T("create.start").bold(); Spacer() } }
                            .disabled(selected == nil)
                    }
                }
                if let e = job.message { Section { Text(e).foregroundColor(job.result == nil ? .red : .orange) } }
                if let r = job.result {
                    Section(header: T("result.ok")) {
                        row("result.frames", "\(r.frames)"); row("result.refs", "\(r.refs)")
                        row("result.missing", "\(r.missing)"); row("result.zip", r.zipOK ? Loc.t("status.ok") : Loc.t("status.fail"))
                        Button { share = true } label: { Label(Loc.t("result.share"), systemImage: "square.and.arrow.up") }
                    }
                }
            }
            .navigationTitle(Loc.t("tab.create"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { presentation.wrappedValue.dismiss() } label: { T("common.close") }.disabled(job.running)
                }
            }
            .sheet(isPresented: $share) { if let u = job.resultURL { ShareSheet(items: [u]) } }
            .onReceive(store.$videos) { vids in
                if let s = selected, !vids.contains(s) { selected = nil }   // selected video was deleted
            }
        }.navigationViewStyle(StackNavigationViewStyle())
        .lockDismiss(job.running)
    }

    private func row(_ k: String, _ v: String) -> some View { HStack { T(k); Spacer(); Text(v).foregroundColor(.secondary) } }
}

// MARK: - Reports

struct ReportsView: View {
    @EnvironmentObject var store: AppStore
    @State private var tab = 0
    @State private var confirmClear = false
    var body: some View {
        Group {
            VStack {
                Picker("", selection: $tab) { T("reports.archive").tag(0); T("reports.history").tag(1) }
                    .pickerStyle(SegmentedPickerStyle()).padding(.horizontal)
                if (tab == 0 ? store.reports.isEmpty : store.history.isEmpty) {
                    Spacer(); T("reports.empty").foregroundColor(.secondary); Spacer()
                } else if tab == 0 {
                    List(store.reports) { r in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(r.date) \(r.time) • \(r.video)").font(.headline)
                            Text(r.report).font(.system(.caption, design: .monospaced))
                        }
                    }
                } else {
                    List(store.history) { h in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack { Text("\(h.date) \(h.time)").font(.subheadline); Spacer()
                                Text(Loc.t(statusKey(h.status))).foregroundColor(h.status == "ok" ? .green : (h.status == "cancelled" ? .orange : .red)) }
                            Text(h.video).font(.headline)
                            Text(String(format: "%@ → %d • %.2fs", (h.output as NSString).lastPathComponent, h.frames, h.elapsed))
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(Loc.t("tab.reports"))
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button { confirmClear = true } label: { Image(systemName: "trash") } } }
            .alert(isPresented: $confirmClear) {
                Alert(title: T("common.confirm"), primaryButton: .destructive(T("reports.clear")) {
                    store.clear(tab == 0 ? store.reportsURL : store.historyURL) }, secondaryButton: .cancel(T("common.cancel")))
            }
        }
    }
    private func statusKey(_ s: String) -> String { s == "ok" ? "status.ok" : (s == "cancelled" ? "status.cancelled" : "status.fail") }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.presentationMode) private var presentation
    var onChooseOutputFolder: (() -> Void)? = nil

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Picker(Loc.t("settings.language"), selection: $store.language) {
                        T("lang.system").tag("system")
                        T("lang.ar").tag("ar")
                        T("lang.en").tag("en")
                    }
                }
                Section {
                    NavigationLink(destination: LibraryView()) { T("settings.library") }
                    NavigationLink(destination: ReportsView()) { T("settings.reports") }
                }
                Section(header: T("settings.output")) {
                    Text(store.outputFolderName ?? Loc.t("settings.output.default"))
                        .foregroundColor(.secondary)
                    T("settings.output.hint")
                    Button(action: { onChooseOutputFolder?() }) {
                        T("settings.output.choose")
                    }
                }
                Section(header: T("settings.errors")) {
                    NavigationLink(destination: ErrorLogView()) { T("settings.errors") }
                    Button { store.clear(store.errorsURL) } label: { T("settings.errors.clear") }
                }
                Section {
                    NavigationLink(destination: AboutView()) { T("about.title") }
                }
            }
            .listRowBackground(Color.white.opacity(0.065))
            .foregroundColor(.white)
            .accentColor(Color(red: 0.22, green: 0.48, blue: 1.0))
            .background(LinearGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.035, green: 0.045, blue: 0.105),
                    Color(red: 0.075, green: 0.055, blue: 0.17)
                ]),
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .navigationTitle(Loc.t("tab.settings"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { presentation.wrappedValue.dismiss() } label: { T("common.close") }
                }
            }
        }.navigationViewStyle(StackNavigationViewStyle()).preferredColorScheme(.dark)
    }
}

struct ErrorLogView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        ScrollView { Text((try? String(contentsOf: store.errorsURL, encoding: .utf8)) ?? "—")
            .font(.system(.caption, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).padding() }
            .navigationTitle(Loc.t("settings.errors"))
    }
}

struct AboutView: View {
    private var version: String {
        let i = Bundle.main.infoDictionary
        return "\(i?["CFBundleShortVersionString"] as? String ?? "?") (\(i?["CFBundleVersion"] as? String ?? "?"))"
    }
    var body: some View {
        List {
            HStack { T("about.app"); Spacer(); Text("MJ Wallpaper").foregroundColor(.secondary) }
            HStack { T("about.version"); Spacer(); Text(version).foregroundColor(.secondary) }
            HStack { T("about.dev"); Spacer(); Text("@hamade_jmj").foregroundColor(.secondary) }
            Link(destination: URL(string: "https://x.com/hamade_jmj")!) {
                HStack { T("about.x"); Spacer(); Text("x.com/hamade_jmj") } }
            T("about.privacy").font(.footnote).foregroundColor(.secondary)
        }.navigationTitle(Loc.t("about.title"))
    }
}
