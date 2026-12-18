import SwiftUI

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.presentationMode) private var presentation
    var isBusy: Bool = false

    @State private var showFolderPicker = false
    @State private var confirmCleanup = false
    @State private var cleaning = false

    var body: some View {
        NavigationView {
            ZStack {
                MJBackground()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 19) {
                        topBar
                        folderPanel
                        languagePanel
                        storagePanel
                        recordsPanel
                        AboutCard()
                    }
                    .padding(.horizontal, 19)
                    .padding(.top, 13)
                    .padding(.bottom, 32)
                }
            }
            .navigationBarHidden(true)
        }
        .navigationViewStyle(StackNavigationViewStyle())
        
        .sheet(isPresented: $showFolderPicker) {
            FolderPicker(
                onPick: { url in
                    showFolderPicker = false
                    DispatchQueue.main.async { store.setOutputFolder(url) }
                },
                onCancel: { showFolderPicker = false }
            )
        }
        .alert(isPresented: $confirmCleanup) {
            Alert(
                title: L("storage.cleanup.confirm.title"),
                message: L("storage.cleanup.confirm.msg"),
                primaryButton: .destructive(L("storage.cleanup")) {
                    cleaning = true
                    store.cleanUnusedFiles { cleaning = false }
                },
                secondaryButton: .cancel(L("common.cancel"))
            )
        }
        .onAppear { store.refreshStorageStats() }
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("MJ  /  CONTROL CENTER")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(2.0)
                    .foregroundColor(MJ.blue.opacity(0.9))
                L("tab.settings")
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .foregroundColor(MJ.text())
            }
            Spacer()
            MJCircleButton(
                systemName: "xmark",
                action: { presentation.wrappedValue.dismiss() },
                label: Loc.t("common.close")
            )
        }
        .padding(.bottom, 3)
    }

    private func heading(_ key: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.13))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            L(key)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(MJ.text())
            Spacer(minLength: 0)
        }
    }

    private var folderPanel: some View {
        VStack(alignment: .leading, spacing: 15) {

            heading("settings.output", icon: "folder.fill", tint: MJ.blue)

            HStack(alignment: .top, spacing: 11) {

                Image(systemName: "folder.badge.gearshape")

                    .font(.system(size: 19, weight: .medium))

                    .foregroundColor(MJ.blue)

                    .frame(width: 43, height: 43)

                    .background(MJ.blue.opacity(0.12))

                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

                VStack(alignment: .leading, spacing: 5) {

                    Text(store.outputFolderName ?? Loc.t("settings.output.none"))

                        .font(.system(size: 14, weight: .semibold))

                        .foregroundColor(MJ.text())

                        .lineLimit(2)

                        .fixedSize(horizontal: false, vertical: true)

                    Text(Loc.t(store.outputFolderNeedsSelection

                               ? "settings.output.status.need"

                               : "settings.output.status.ok"))

                        .font(.system(size: 11, weight: .medium))

                        .foregroundColor(store.outputFolderNeedsSelection

                                         ? MJ.danger : MJ.success)

                        .fixedSize(horizontal: false, vertical: true)

                }

                Spacer(minLength: 0)

                Circle()

                    .fill(store.outputFolderNeedsSelection ? MJ.danger : MJ.success)

                    .frame(width: 8, height: 8)

                    .padding(.top, 5)

            }

            .padding(12)

            .background(MJ.isNight ? Color(red: 0.11, green: 0.125, blue: 0.19) : Color.white.opacity(0.035))

            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))

            Button { showFolderPicker = true } label: {

                HStack(spacing: 8) {

                    Image(systemName: "arrow.up.doc")

                    L(store.outputFolderNeedsSelection

                      ? "settings.output.choose" : "settings.output.change")

                }

                .font(.system(size: 13, weight: .bold))

                .frame(maxWidth: .infinity)

            }

            .buttonStyle(MJPrimaryButtonStyle())

        }

        .padding(16)

        .frame(maxWidth: .infinity, alignment: .leading)

        .background(

            LinearGradient(

                colors: [(MJ.isNight ? Color(red: 0.045, green: 0.065, blue: 0.12) : Color(red: 0.075, green: 0.13, blue: 0.23)),

                         (MJ.isNight ? Color(red: 0.025, green: 0.038, blue: 0.085) : Color(red: 0.055, green: 0.075, blue: 0.14))],

                startPoint: .topLeading,

                endPoint: .bottomTrailing

            )

        )

        .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))

        .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous)

            .stroke(MJ.blue.opacity(0.24), lineWidth: 1))

    }

    private var languagePanel: some View {

        VStack(alignment: .leading, spacing: 14) {

            heading("settings.appearance", icon: "globe", tint: Color.purple)

            HStack(spacing: 8) {

                Image(systemName: "character.bubble")

                    .font(.system(size: 13, weight: .semibold))

                    .foregroundColor(MJ.text(0.65))

                L("settings.language")

                    .font(.system(size: 12, weight: .semibold))

                    .foregroundColor(MJ.text(0.72))

            }

            MJSegmented(items: [

                .init(id: 0, title: Loc.t("lang.system")),

                .init(id: 1, title: Loc.t("lang.ar")),

                .init(id: 2, title: Loc.t("lang.en"))

            ], selection: Binding(

                get: { store.language == "ar" ? 1 : (store.language == "en" ? 2 : 0) },

                set: { store.language = [0: "system", 1: "ar", 2: "en"][$0] ?? "system" }

            ))

            HStack(spacing: 8) {
                Image(systemName: "moon.stars")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(MJ.text(0.65))
                L("settings.theme")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(MJ.text(0.72))
            }

            MJSegmented(items: [
                .init(id: 0, title: "Light"),
                .init(id: 1, title: "Dark"),
                .init(id: 2, title: "System")
            ], selection: Binding(
                get: {
                    switch store.appearance {
                    case "light": return 0
                    case "dark": return 1
                    default: return 2
                    }
                },
                set: {
                    store.appearance = [0: "light", 1: "dark", 2: "system"][$0] ?? "system"
                }
            ))

        }

        .padding(16)

        .frame(maxWidth: .infinity, alignment: .leading)

        .background(MJ.isNight ? Color(red: 0.085, green: 0.10, blue: 0.16) : Color.white.opacity(0.045))

        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))

       .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)

            .stroke(Color.white.opacity(MJ.isNight ? 0.065 : 0.075), lineWidth: 1))

    }

    private var storagePanel: some View {

        let st = store.storageStats

        return VStack(alignment: .leading, spacing: 14) {

            heading("settings.storage", icon: "externaldrive.fill", tint: MJ.success)

            HStack(spacing: 8) {

                storageTile("storage.videos", value: MJFormat.size(st.videosBytes),

                            count: "\(st.videosCount)", color: MJ.blue,

                            icon: "film")

                storageTile("storage.pending", value: MJFormat.size(st.pendingBytes),

                            count: "\(store.pendingWallpapers.count)", color: Color.purple,

                            icon: "clock")

                storageTile("storage.thumbs", value: MJFormat.size(st.thumbsBytes),

                            count: nil, color: MJ.success,

                            icon: "photo")

            }

            HStack {

                VStack(alignment: .leading, spacing: 3) {

                    L("storage.total")

                        .font(.system(size: 11, weight: .medium))

                        .foregroundColor(MJ.text(0.58))

                    Text(MJFormat.size(st.total))

                        .font(.system(size: 20, weight: .bold, design: .rounded))

                        .foregroundColor(MJ.text())

                }

                Spacer()

                Image(systemName: "internaldrive")

                    .font(.system(size: 22, weight: .light))

                    .foregroundColor(MJ.blue.opacity(0.8))

            }

            .padding(.top, 3)

            Text(Loc.t("storage.hint"))

                .font(.system(size: 10))

                .foregroundColor(MJ.text(0.48))

                .fixedSize(horizontal: false, vertical: true)

            Button { confirmCleanup = true } label: {

                HStack(spacing: 8) {

                    if cleaning {

                        ProgressView().progressViewStyle(

                            CircularProgressViewStyle(tint: .white))

                    } else {

                        Image(systemName: "sparkles")

                    }

                    L("storage.cleanup")

                        .font(.system(size: 13, weight: .semibold))

                }

                .frame(maxWidth: .infinity)

            }

            .buttonStyle(MJSecondaryButtonStyle())

            .disabled(isBusy || cleaning)

            .opacity(isBusy ? 0.48 : 1)

            if isBusy {

                HStack(spacing: 6) {

                    Image(systemName: "lock.fill")

                    L("storage.busy")

                }

                .font(.system(size: 10))

                .foregroundColor(MJ.text(0.5))

            }

        }

        .padding(16)

        .frame(maxWidth: .infinity, alignment: .leading)

        .background(MJ.isNight ? Color(red: 0.07, green: 0.085, blue: 0.145) : Color(red: 0.065, green: 0.09, blue: 0.16))

        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)

            .stroke(MJ.success.opacity(0.16), lineWidth: 1))

    }

    private func storageTile(_ key: String, value: String, count: String?,

                             color: Color, icon: String) -> some View {

        VStack(alignment: .leading, spacing: 8) {

            Image(systemName: icon)

                .font(.system(size: 13, weight: .semibold))

                .foregroundColor(color)

            Text(value)

                .font(.system(size: 12, weight: .bold, design: .rounded))

                .foregroundColor(MJ.text())

                .lineLimit(1)

                .minimumScaleFactor(0.75)

            VStack(alignment: .leading, spacing: 2) {

                L(key)

                    .font(.system(size: 9, weight: .medium))

                    .foregroundColor(MJ.text(0.66))

                    .lineLimit(1)

                    .minimumScaleFactor(0.75)

                if let count = count {

                    Text(count)

                        .font(.system(size: 9))

                        .foregroundColor(MJ.text(0.4))

                }

            }

        }

        .frame(maxWidth: .infinity, minHeight: 83, alignment: .leading)

        .padding(.horizontal, 9)

        .padding(.vertical, 10)

        .background(color.opacity(0.075))

        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)

            .stroke(color.opacity(0.15), lineWidth: 1))

    }

    private var recordsPanel: some View {

        VStack(alignment: .leading, spacing: 11) {

            heading("settings.records", icon: "doc.text.fill", tint: Color.orange)

            navRow("settings.reports", icon: "chart.bar.doc.horizontal",

                   destination: ReportsView(), detail: "clock.arrow.circlepath")

            Rectangle().fill(Color.white.opacity(MJ.isNight ? 0.055 : 0.07)).frame(height: 1)

            navRow("settings.errors", icon: "exclamationmark.bubble",

                   destination: ErrorLogView(), detail: "list.bullet.rectangle")

        }

        .padding(16)

        .background(MJ.isNight ? Color(red: 0.085, green: 0.10, blue: 0.16) : Color.white.opacity(0.045))

        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))

        .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)

            .stroke(Color.white.opacity(MJ.isNight ? 0.065 : 0.075), lineWidth: 1))

    }

    private func navRow<D: View>(_ key: String, icon: String,

                                 destination: D, detail: String) -> some View {

        NavigationLink(destination: destination.environmentObject(store)) {

            HStack(spacing: 12) {

                Image(systemName: icon)

                    .font(.system(size: 15, weight: .semibold))

                    .foregroundColor(MJ.blue)

                    .frame(width: 36, height: 36)

                    .background(MJ.blue.opacity(0.11))

                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                L(key)

                    .font(.system(size: 13, weight: .semibold))

                    .foregroundColor(MJ.text())

                Spacer()

                Image(systemName: detail)

                    .font(.system(size: 12))

                    .foregroundColor(MJ.text(0.28))

                Image(systemName: store.isArabic ? "chevron.left" : "chevron.right")

                    .font(.system(size: 11, weight: .semibold))

                    .foregroundColor(MJ.text(0.42))

            }

            .padding(.vertical, 5)

            .contentShape(Rectangle())

        }

    }

}

// MARK: - About

struct AboutCard: View {

    @EnvironmentObject var store: AppStore

    private var version: String {

        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"

    }

    private var build: String {

        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"

    }

    var body: some View {

        VStack(spacing: 13) {

            ZStack {

                Circle()

                    .fill(MJ.blue.opacity(0.10))

                    .frame(width: 94, height: 94)

                Circle()

                    .stroke(MJ.blue.opacity(0.17), lineWidth: 1)

                    .frame(width: 94, height: 94)

                MJLogo()

            }

            L("home.tagline")

                .font(.system(size: 12))

                .foregroundColor(MJ.text(0.62))

                .multilineTextAlignment(.center)

                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {

                versionChip("about.version", value: version)

                versionChip("about.build", value: build)

            }

            Rectangle().fill(Color.white.opacity(MJ.isNight ? 0.055 : 0.08)).frame(height: 1)

            HStack {

                L("about.dev")

                    .font(.system(size: 12))

                    .foregroundColor(MJ.text(0.58))

                Spacer()

                Text("@hamade_jmj")

                    .font(.system(size: 12, weight: .semibold))

                    .foregroundColor(MJ.text())

            }

            if let url = URL(string: "https://x.com/hamade_jmj") {

                Link(destination: url) {

                    HStack(spacing: 7) {

                        Image(systemName: "link")

                        L("about.x")

                        Text("x.com/hamade_jmj")

                            .foregroundColor(MJ.text(0.55))

                    }

                    .font(.system(size: 11, weight: .semibold))

                    .foregroundColor(MJ.blue)

                }

            }

            L("about.privacy")

                .font(.system(size: 10))

                .foregroundColor(MJ.text(0.43))

                .multilineTextAlignment(.center)

                .fixedSize(horizontal: false, vertical: true)

        }

        .padding(18)

        .frame(maxWidth: .infinity)

        .background(

            LinearGradient(

                colors: [(MJ.isNight ? Color(red: 0.045, green: 0.055, blue: 0.105) : Color(red: 0.075, green: 0.095, blue: 0.17)),

                         (MJ.isNight ? Color(red: 0.025, green: 0.035, blue: 0.078) : Color(red: 0.045, green: 0.06, blue: 0.11))],

                startPoint: .top,

                endPoint: .bottom

            )

        )

        .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))

        .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous)

            .stroke(Color.purple.opacity(0.20), lineWidth: 1))

    }

    private func versionChip(_ key: String, value: String) -> some View {

        HStack(spacing: 5) {

            L(key).foregroundColor(MJ.text(0.48))

            Text(value).foregroundColor(MJ.text())

                .fontWeight(.bold)

        }

        .font(.system(size: 10))

        .padding(.horizontal, 11)

        .padding(.vertical, 7)

        .background(Color.white.opacity(MJ.isNight ? 0.04 : 0.055))

        .clipShape(Capsule())

    }

}

// MARK: - Reports / history / error log (unchanged behaviour)

struct ReportsView: View {
    @EnvironmentObject var store: AppStore
    @State private var tab = 0
    @State private var confirmClear = false
    @State private var shareItem: ShareItem?

    var body: some View {
        ZStack {
            MJBackground()
            VStack(spacing: 12) {
                MJSegmented(items: [.init(id: 0, title: Loc.t("reports.archive")), .init(id: 1, title: Loc.t("reports.history"))], selection: $tab)
                    .padding(.horizontal, 20).padding(.top, 8)
                if (tab == 0 ? store.reports.isEmpty : store.history.isEmpty) {
                    Spacer(); L("reports.empty").foregroundColor(MJ.text(0.55)); Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            if tab == 0 {
                                ForEach(store.reports) { r in
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("\(r.date) \(r.time) • \(r.video)").font(.system(size: 13, weight: .bold)).foregroundColor(MJ.text())
                                        Text(r.report).font(.system(.caption, design: .monospaced)).foregroundColor(MJ.text(0.7))
                                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).mjCard(radius: 16)
                                }
                            } else {
                                ForEach(store.history) { h in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text("\(h.date) \(h.time)").font(.system(size: 12)).foregroundColor(MJ.text(0.6))
                                            Spacer()
                                            Text(Loc.t(statusKey(h.status))).font(.system(size: 12, weight: .bold))
                                                .foregroundColor(h.status == "ok" ? MJ.success : (h.status == "cancelled" ? .orange : MJ.danger))
                                        }
                                        Text(h.video).font(.system(size: 14, weight: .semibold)).foregroundColor(MJ.text())
                                        Text(String(format: "%@ → %d • %.2fs", (h.output as NSString).lastPathComponent, h.frames, h.elapsed))
                                            .font(.system(size: 11)).foregroundColor(MJ.text(0.5))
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
        .toolbar {

            ToolbarItemGroup(placement: .navigationBarTrailing) {

                Button {

                    shareItem = ShareItem(url: tab == 0 ? store.reportsURL : store.historyURL)

                } label: { Image(systemName: "square.and.arrow.up") }

                .disabled(tab == 0 ? store.reports.isEmpty : store.history.isEmpty)

                Button { confirmClear = true } label: { Image(systemName: "trash") }

            }

        }

        .sheet(item: $shareItem) { item in ShareSheet(items: [item.url]) }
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
    @State private var shareItem: ShareItem?
    var body: some View {
        ZStack {
            MJBackground()
            ScrollView {
                Text(text.isEmpty ? "—" : text).font(.system(.caption, design: .monospaced)).foregroundColor(MJ.text(0.8))
                    .frame(maxWidth: .infinity, alignment: .leading).padding()
            }
        }
        .navigationBarTitle(Text(Loc.t("settings.errors")), displayMode: .inline)
        .navigationBarHidden(false)
        .toolbar {

            ToolbarItemGroup(placement: .navigationBarTrailing) {

                Button {

                    shareItem = ShareItem(url: store.errorsURL)

                } label: { Image(systemName: "square.and.arrow.up") }

                .disabled(text.isEmpty)

                Button { confirmClear = true } label: { Image(systemName: "trash") }

            }

        }

        .sheet(item: $shareItem) { item in ShareSheet(items: [item.url]) }
        .alert(isPresented: $confirmClear) {
            Alert(title: L("common.confirm"), primaryButton: .destructive(L("settings.errors.clear")) {
                store.clear(store.errorsURL); text = "" }, secondaryButton: .cancel(L("common.cancel")))
        }
        .onAppear { text = (try? String(contentsOf: store.errorsURL, encoding: .utf8)) ?? "" }
    }
}
