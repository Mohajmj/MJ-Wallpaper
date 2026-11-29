import SwiftUI

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.presentationMode) private var presentation
    /// True while a conversion runs or is being named: cleanup is disabled so it can't remove files in use.
    var isBusy: Bool = false

    @State private var showFolderPicker = false
    @State private var confirmCleanup = false
    @State private var cleaning = false

    var body: some View {
        NavigationView {
            ZStack {
                MJBackground()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 16) {
                        topBar
                        folderCard
                        appearanceCard
                        storageCard
                        logsCard
                        AboutCard()
                    }
                    .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 30)
                }
            }
            .navigationBarHidden(true)
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showFolderPicker) {
            FolderPicker(onPick: { url in showFolderPicker = false; DispatchQueue.main.async { store.setOutputFolder(url) } },
                         onCancel: { showFolderPicker = false })
        }
        .alert(isPresented: $confirmCleanup) {
            Alert(title: L("storage.cleanup.confirm.title"), message: L("storage.cleanup.confirm.msg"),
                  primaryButton: .destructive(L("storage.cleanup")) {
                      cleaning = true
                      store.cleanUnusedFiles { cleaning = false }
                  },
                  secondaryButton: .cancel(L("common.cancel")))
        }
        .onAppear { store.refreshStorageStats() }
    }

    private var topBar: some View {
        HStack {
            L("tab.settings").font(.system(size: 26, weight: .bold, design: .rounded)).foregroundColor(.white)
            Spacer()
            MJCircleButton(systemName: "xmark", action: { presentation.wrappedValue.dismiss() }, label: Loc.t("common.close"))
        }
    }

    private func card<Content: View>(_ titleKey: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 30, height: 30).background(MJ.accentDiagonal).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                L(titleKey).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
            }
            content()
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).mjCard()
    }

    // Save folder
    private var folderCard: some View {
        card("settings.output", icon: "folder.fill") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle().fill(store.outputFolderNeedsSelection ? MJ.danger : MJ.success).frame(width: 8, height: 8)
                    Text(store.outputFolderName ?? Loc.t("settings.output.none"))
                        .font(.system(size: 15, weight: .semibold)).foregroundColor(.white).lineLimit(2)
                }
                Text(Loc.t(store.outputFolderNeedsSelection ? "settings.output.status.need" : "settings.output.status.ok"))
                    .font(.system(size: 12)).foregroundColor(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                Button { showFolderPicker = true } label: {
                    L(store.outputFolderNeedsSelection ? "settings.output.choose" : "settings.output.change").font(.system(size: 14, weight: .bold))
                }.buttonStyle(MJPrimaryButtonStyle())
            }
        }
    }

    // Appearance: the app is dark-only by design; the only real appearance option is the language.
    private var appearanceCard: some View {
        card("settings.appearance", icon: "paintpalette.fill") {
            VStack(alignment: .leading, spacing: 10) {
                L("settings.language").font(.system(size: 12, weight: .semibold)).foregroundColor(.white.opacity(0.55))
                MJSegmented(items: [
                    .init(id: 0, title: Loc.t("lang.system")),
                    .init(id: 1, title: Loc.t("lang.ar")),
                    .init(id: 2, title: Loc.t("lang.en"))
                ], selection: Binding(
                    get: { store.language == "ar" ? 1 : (store.language == "en" ? 2 : 0) },
                    set: { store.language = [0: "system", 1: "ar", 2: "en"][$0] ?? "system" }))
            }
        }
    }

    // Storage
    private var storageCard: some View {
        let st = store.storageStats
        return card("settings.storage", icon: "internaldrive.fill") {
            VStack(alignment: .leading, spacing: 10) {
                storageRow("storage.videos", MJFormat.size(st.videosBytes), "\(st.videosCount)")
                storageRow("storage.pending", MJFormat.size(st.pendingBytes), "\(store.pendingWallpapers.count)")
                storageRow("storage.thumbs", MJFormat.size(st.thumbsBytes), nil)
                Divider().background(Color.white.opacity(0.1))
                HStack {
                    L("storage.total").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                    Spacer()
                    Text(MJFormat.size(st.total)).font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                }
                L("storage.hint").font(.system(size: 11)).foregroundColor(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
                Button { confirmCleanup = true } label: {
                    HStack(spacing: 8) {
                        if cleaning { ProgressView().progressViewStyle(CircularProgressViewStyle(tint: .white)) }
                        L("storage.cleanup").font(.system(size: 14, weight: .semibold))
                    }
                }
                .buttonStyle(MJSecondaryButtonStyle()).disabled(isBusy || cleaning)
                .opacity(isBusy ? 0.5 : 1)
                if isBusy { L("storage.busy").font(.system(size: 11)).foregroundColor(.white.opacity(0.5)) }
            }
        }
    }

    private func storageRow(_ key: String, _ size: String, _ count: String?) -> some View {
        HStack {
            L(key).font(.system(size: 13)).foregroundColor(.white.opacity(0.75))
            if let c = count { Text("(\(c))").font(.system(size: 12)).foregroundColor(.white.opacity(0.4)) }
            Spacer()
            Text(size).font(.system(size: 13, weight: .medium)).foregroundColor(.white.opacity(0.9))
        }
    }

    // History / reports / error log (kept from earlier versions)
    private var logsCard: some View {
        card("settings.records", icon: "doc.text.fill") {
            VStack(spacing: 0) {
                navRow("settings.reports", icon: "chart.bar.doc.horizontal", destination: ReportsView())
                Divider().background(Color.white.opacity(0.08))
                navRow("settings.errors", icon: "exclamationmark.bubble", destination: ErrorLogView())
            }
        }
    }

    private func navRow<D: View>(_ key: String, icon: String, destination: D) -> some View {
        NavigationLink(destination: destination.environmentObject(store)) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundColor(MJ.blue).frame(width: 24)
                L(key).font(.system(size: 14, weight: .medium)).foregroundColor(.white)
                Spacer()
                Image(systemName: store.isArabic ? "chevron.left" : "chevron.right").font(.system(size: 12)).foregroundColor(.white.opacity(0.4))
            }.padding(.vertical, 12).contentShape(Rectangle())
        }
    }
}

// MARK: - About

struct AboutCard: View {
    @EnvironmentObject var store: AppStore

    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    private var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?" }

    var body: some View {
        VStack(spacing: 14) {
            MJLogo()
            L("home.tagline").font(.system(size: 13)).foregroundColor(.white.opacity(0.65)).multilineTextAlignment(.center)
            VStack(spacing: 0) {
                row("about.version", "\(version)")
                Divider().background(Color.white.opacity(0.08))
                row("about.build", "\(build)")
                Divider().background(Color.white.opacity(0.08))
                row("about.dev", "@hamade_jmj")
            }
            if let url = URL(string: "https://x.com/hamade_jmj") {
                Link(destination: url) {
                    HStack(spacing: 8) { Image(systemName: "link"); L("about.x"); Text("x.com/hamade_jmj").foregroundColor(.white.opacity(0.6)) }
                        .font(.system(size: 13, weight: .semibold)).foregroundColor(MJ.blue)
                }
            }
            L("about.privacy").font(.system(size: 11)).foregroundColor(.white.opacity(0.5)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18).frame(maxWidth: .infinity).mjCard()
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack {
            L(key).font(.system(size: 13)).foregroundColor(.white.opacity(0.65))
            Spacer()
            Text(value).font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
        }.padding(.vertical, 10)
    }
}

// MARK: - Reports / history / error log (unchanged behaviour)

struct ReportsView: View {
    @EnvironmentObject var store: AppStore
    @State private var tab = 0
    @State private var confirmClear = false

    var body: some View {
        ZStack {
            MJBackground()
            VStack(spacing: 12) {
                MJSegmented(items: [.init(id: 0, title: Loc.t("reports.archive")), .init(id: 1, title: Loc.t("reports.history"))], selection: $tab)
                    .padding(.horizontal, 20).padding(.top, 8)
                if (tab == 0 ? store.reports.isEmpty : store.history.isEmpty) {
                    Spacer(); L("reports.empty").foregroundColor(.white.opacity(0.55)); Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            if tab == 0 {
                                ForEach(store.reports) { r in
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("\(r.date) \(r.time) • \(r.video)").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                                        Text(r.report).font(.system(.caption, design: .monospaced)).foregroundColor(.white.opacity(0.7))
                                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).mjCard(radius: 16)
                                }
                            } else {
                                ForEach(store.history) { h in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text("\(h.date) \(h.time)").font(.system(size: 12)).foregroundColor(.white.opacity(0.6))
                                            Spacer()
                                            Text(Loc.t(statusKey(h.status))).font(.system(size: 12, weight: .bold))
                                                .foregroundColor(h.status == "ok" ? MJ.success : (h.status == "cancelled" ? .orange : MJ.danger))
                                        }
                                        Text(h.video).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                                        Text(String(format: "%@ → %d • %.2fs", (h.output as NSString).lastPathComponent, h.frames, h.elapsed))
                                            .font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
                                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).mjCard(radius: 16)
                                }
                            }
                        }.padding(.horizontal, 20).padding(.bottom, 24)
                    }
                }
            }
        }
        .navigationBarTitle(Text(Loc.t("tab.reports")), displayMode: .inline)
        .navigationBarHidden(false)
        .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button { confirmClear = true } label: { Image(systemName: "trash") } } }
        .alert(isPresented: $confirmClear) {
            Alert(title: L("common.confirm"), primaryButton: .destructive(L("reports.clear")) {
                store.clear(tab == 0 ? store.reportsURL : store.historyURL) }, secondaryButton: .cancel(L("common.cancel")))
        }
    }
    private func statusKey(_ s: String) -> String { s == "ok" ? "status.ok" : (s == "cancelled" ? "status.cancelled" : "status.fail") }
}

struct ErrorLogView: View {
    @EnvironmentObject var store: AppStore
    @State private var confirmClear = false
    @State private var text = ""
    var body: some View {
        ZStack {
            MJBackground()
            ScrollView {
                Text(text.isEmpty ? "—" : text).font(.system(.caption, design: .monospaced)).foregroundColor(.white.opacity(0.8))
                    .frame(maxWidth: .infinity, alignment: .leading).padding()
            }
        }
        .navigationBarTitle(Text(Loc.t("settings.errors")), displayMode: .inline)
        .navigationBarHidden(false)
        .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button { confirmClear = true } label: { Image(systemName: "trash") } } }
        .alert(isPresented: $confirmClear) {
            Alert(title: L("common.confirm"), primaryButton: .destructive(L("settings.errors.clear")) {
                store.clear(store.errorsURL); text = "" }, secondaryButton: .cancel(L("common.cancel")))
        }
        .onAppear { text = (try? String(contentsOf: store.errorsURL, encoding: .utf8)) ?? "" }
    }
}
