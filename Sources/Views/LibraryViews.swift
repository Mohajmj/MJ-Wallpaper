import SwiftUI

/// Unified library: "Created wallpapers" (delivered to the external folder) and
/// "Waiting to be saved" (converted, name/save postponed). The waiting tab exists only when there are items.
struct LibraryView: View {
    @EnvironmentObject var store: AppStore
    var initialTab: Int
    var onClose: () -> Void
    var embedded: Bool = false
    var embeddedTab: Binding<Int>? = nil
    var onRequestSave: ((PendingWallpaper) -> Void)? = nil
    var onRequestDetails: ((OutputFile) -> Void)? = nil

    @State private var tab: Int
    @State private var shareURL: URL?
    @State private var detailsOutput: OutputFile?
    @State private var namingItem: PendingWallpaper?
    @State private var alert: LibraryAlert?

    init(initialTab: Int = 0, onClose: @escaping () -> Void, embedded: Bool = false, embeddedTab: Binding<Int>? = nil, onRequestSave: ((PendingWallpaper) -> Void)? = nil, onRequestDetails: ((OutputFile) -> Void)? = nil) {
        self.initialTab = initialTab == 1 ? 1 : 0
        self.onClose = onClose
        self.embedded = embedded
        self.embeddedTab = embeddedTab
        self.onRequestSave = onRequestSave
        self.onRequestDetails = onRequestDetails
        _tab = State(initialValue: initialTab == 1 ? 1 : 0)
    }

    private var hasPending: Bool { !store.pendingWallpapers.isEmpty }
    private var effectiveTab: Int { embedded ? (embeddedTab?.wrappedValue ?? tab) : (tab == 1 && (hasPending || initialTab == 1) ? 1 : 0) }

    @ViewBuilder
    var body: some View {
        if embedded {
            withLibraryPresentation(embeddedRows)
        } else {
            withLibraryPresentation(standaloneContent)
        }
    }

    private var embeddedRows: some View {
        LazyVStack(spacing: 10) {
            if effectiveTab == 0 {
                if store.outputs.isEmpty {
                    MJEmptyState(icon: "sparkles.rectangle.stack", titleKey: store.outputFolderNeedsSelection ? "lib.folder.missing" : "home.wallpapers.empty")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 34)
                } else {
                    ForEach(store.outputs) { output in createdRow(output) }
                }
            } else {
                if store.pendingWallpapers.isEmpty {
                    MJEmptyState(icon: "clock.fill", titleKey: "home.pending.empty")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 34)
                } else {
                    ForEach(store.pendingWallpapers) { item in pendingRow(item) }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 24)
        .animation(.easeInOut(duration: 0.22), value: effectiveTab)
    }

    private var standaloneContent: some View {
        ZStack {
            MJBackground()
            VStack(spacing: 16) {
                topBar
                if hasPending || initialTab == 1 {
                    MJSegmented(items: [
                        .init(id: 0, title: Loc.t("lib.wallpapers"), badge: store.outputs.count),
                        .init(id: 1, title: Loc.t("lib.pending"), badge: store.pendingWallpapers.count)
                    ], selection: $tab).padding(.horizontal, 20)
                }
                ZStack {
                    if effectiveTab == 0 { createdList.transition(.opacity) }
                    else { pendingList.transition(.opacity) }
                }
                .animation(.easeInOut(duration: 0.22), value: effectiveTab)
            }
            .padding(.top, 14)
            if let o = detailsOutput {
                MJOverlay(dismiss: { withAnimation(.easeInOut(duration: 0.22)) { detailsOutput = nil } }) {
                    DetailsCard(output: o, thumbnail: store.meta(for: o)?.thumbnailFilename,
                                onClose: { withAnimation(.easeInOut(duration: 0.22)) { detailsOutput = nil } })
                        .environmentObject(store)
                }.zIndex(10)
            }
            if let item = namingItem {
                MJOverlay {
                    NamingCard(item: item,
                               onSaved: { _ in withAnimation(.easeInOut(duration: 0.25)) { namingItem = nil; tab = 0 } },
                               onLater: { withAnimation(.easeInOut(duration: 0.25)) { namingItem = nil } })
                        .environmentObject(store)
                }.zIndex(11)
            }
        }
        
    }

    private func withLibraryPresentation<V: View>(_ content: V) -> some View {
        content
            .sheet(item: Binding(get: { shareURL.map { ShareItem(url: $0) } }, set: { shareURL = $0?.url })) { item in
                ShareSheet(items: [item.url], scopeURLs: store.outputFolderForAccess().map { [$0] } ?? [])
            }
            .alert(item: $alert) { (a: LibraryAlert) -> Alert in
                switch a {
                case .output(let o):
                    return Alert(title: L("common.confirm"), message: Text(o.url.lastPathComponent),
                                 primaryButton: .destructive(L("common.delete")) { withAnimation { store.deleteOutput(o) } },
                                 secondaryButton: .cancel(L("common.cancel")))
                case .pending(let p):
                    return Alert(title: L("lib.pending.discard"), message: Text(p.videoFilename),
                                 primaryButton: .destructive(L("common.delete")) { withAnimation { store.discardPending(p) } },
                                 secondaryButton: .cancel(L("common.cancel")))
                }
            }
            .onAppear { store.reload() }
    }

    private var topBar: some View {
        HStack {
            MJLogo(compact: true)
            Spacer()
            L(effectiveTab == 1 ? "home.pending" : "home.wallpapers").font(.system(size: 17, weight: .bold)).foregroundColor(MJ.text())
            Spacer()
            MJCircleButton(systemName: "xmark", action: onClose, label: Loc.t("common.close"))
        }.padding(.horizontal, 20)
    }

    // MARK: created wallpapers

    private var createdList: some View {
        Group {
            if store.outputs.isEmpty {
                VStack { Spacer(); MJEmptyState(icon: "sparkles.rectangle.stack", titleKey: store.outputFolderNeedsSelection ? "lib.folder.missing" : "lib.wallpapers.empty"); Spacer() }
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 10) {
                        ForEach(store.outputs) { o in createdRow(o) }
                    }.padding(.horizontal, 20).padding(.bottom, 24)
                }
            }
        }
    }

    private func createdRow(_ o: OutputFile) -> some View {
        HStack(spacing: 12) {
            ThumbnailView(filename: store.meta(for: o)?.thumbnailFilename, side: 52)
            VStack(alignment: .leading, spacing: 4) {
                // Long names: up to two lines, truncated in the middle so the extension stays visible. Full name is in the details card.
                Text(o.url.lastPathComponent).font(.system(size: 13, weight: .semibold)).foregroundColor(MJ.text())
                    .lineLimit(2).truncationMode(.middle)
                Text(MJFormat.size(o.size)).font(.system(size: 11)).foregroundColor(MJ.text(0.5))
            }
            Spacer(minLength: 4)
            Button { shareURL = o.url } label: {
                Image(systemName: "square.and.arrow.up").font(.system(size: 15)).foregroundColor(MJ.text(0.85)).frame(width: 34, height: 40)
            }.buttonStyle(BorderlessButtonStyle())
            Button { requestDetails(o) } label: {
                Image(systemName: "info.circle").font(.system(size: 17)).foregroundColor(MJ.blue).frame(width: 34, height: 40)
            }.buttonStyle(BorderlessButtonStyle())
        }
        .padding(.horizontal, 12).frame(height: 68)
        .mjCard(radius: 18, fill: 0.055)
        .contextMenu {
            Button { shareURL = o.url } label: { Label(Loc.t("common.share"), systemImage: "square.and.arrow.up") }
            Button { alert = .output(o) } label: { Label(Loc.t("common.delete"), systemImage: "trash") }
        }
    }

    // MARK: waiting to be saved

    private var pendingList: some View {
        Group {
            if store.pendingWallpapers.isEmpty {
                VStack {
                    Spacer()
                    MJEmptyState(icon: "clock.fill", titleKey: "home.pending.empty")
                    Spacer()
                }
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 10) {
                        ForEach(store.pendingWallpapers) { item in pendingRow(item) }
                    }.padding(.horizontal, 20).padding(.bottom, 24)
                }
            }
        }
    }

    private func requestSave(_ item: PendingWallpaper) {
        withAnimation(.easeInOut(duration: 0.25)) {
            if let onRequestSave {
                onRequestSave(item)
            } else {
                namingItem = item
            }
        }
    }

    private func requestDetails(_ output: OutputFile) {
        withAnimation(.easeInOut(duration: 0.22)) {
            if let onRequestDetails {
                onRequestDetails(output)
            } else {
                detailsOutput = output
            }
        }
    }

    private func pendingRow(_ item: PendingWallpaper) -> some View {
        let original = (item.videoFilename as NSString).deletingPathExtension
        let title = item.proposedName.isEmpty ? original : item.proposedName
        return HStack(spacing: 12) {
            ThumbnailView(filename: item.thumbnailFilename, side: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundColor(MJ.text()).lineLimit(2).truncationMode(.middle)
                HStack(spacing: 5) {
                    Image(systemName: "clock").font(.system(size: 10))
                    L("lib.pending.badge").font(.system(size: 11, weight: .medium))
                }.foregroundColor(MJ.violet.opacity(0.95))
            }
            Spacer(minLength: 4)
            Button { requestSave(item) } label: {
                L("lib.pending.save").font(.system(size: 12, weight: .bold)).foregroundColor(MJ.text())
                    .padding(.horizontal, 14).frame(height: 34).background(MJ.accent).clipShape(Capsule())
            }.buttonStyle(BorderlessButtonStyle())
        }
        .padding(.horizontal, 12).frame(height: 68)
        .mjCard(radius: 18, fill: 0.055)
        .contextMenu {
            Button { requestSave(item) } label: { Label(Loc.t("lib.pending.save"), systemImage: "square.and.arrow.down") }
            Button { alert = .pending(item) } label: { Label(Loc.t("lib.pending.discard"), systemImage: "trash") }
        }
    }
}

enum LibraryAlert: Identifiable {
    case output(OutputFile), pending(PendingWallpaper)
    var id: String {
        switch self {
        case .output(let o): return "o-" + o.id
        case .pending(let p): return "p-" + p.id
        }
    }
}

struct ShareItem: Identifiable {
    let url: URL
    var id: String { url.path }
}
