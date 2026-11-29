import SwiftUI
import UIKit

// MARK: - Shared strings helpers

func L(_ key: String) -> Text { Text(Loc.t(key)) }

extension Loc {
    static func f(_ key: String, _ args: CVarArg...) -> String { String(format: t(key), arguments: args) }
}

// MARK: - Palette (identity colours are unchanged from 1.1/1.2)

enum MJ {
    static let ink = Color(red: 0.035, green: 0.045, blue: 0.105)
    static let inkMid = Color(red: 0.075, green: 0.055, blue: 0.17)
    static let blue = Color(red: 0.22, green: 0.48, blue: 1.0)
    static let violet = Color(red: 0.58, green: 0.30, blue: 0.98)
    static let success = Color(red: 0.30, green: 0.85, blue: 0.60)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.48)

    static var accent: LinearGradient {
        LinearGradient(gradient: Gradient(colors: [blue, violet]), startPoint: .leading, endPoint: .trailing)
    }
    static var accentDiagonal: LinearGradient {
        LinearGradient(gradient: Gradient(colors: [blue, violet]), startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

enum MJFormat {
    static func size(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_048_576
        if mb >= 1 { return String(format: "%.2f MB", mb) }
        return String(format: "%.0f KB", max(Double(bytes) / 1024, 0))
    }
    static func seconds(_ s: Double) -> String { String(format: "%.2f s", s) }
    static func dateTime(_ d: Date, arabic: Bool) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: arabic ? "ar-u-nu-latn" : "en_US")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: d)
    }
}

// MARK: - Background

/// The main app background: same gradient as before, plus two soft glows.
struct MJBackground: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        ZStack {
            LinearGradient(gradient: Gradient(colors: [MJ.ink, MJ.inkMid, MJ.ink]),
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(MJ.violet.opacity(0.18)).frame(width: 250, height: 250).blur(radius: 75)
                .offset(x: store.isArabic ? 150 : -150, y: -260)
            Circle().fill(MJ.blue.opacity(0.14)).frame(width: 220, height: 220).blur(radius: 70)
                .offset(x: store.isArabic ? -160 : 160, y: 250)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Surfaces

struct MJCard: ViewModifier {
    var radius: CGFloat = 22
    var fill: Double = 0.06
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.white.opacity(fill))
                    .shadow(color: Color.black.opacity(0.28), radius: 12, x: 0, y: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(LinearGradient(gradient: Gradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.03)]),
                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            )
    }
}

extension View {
    func mjCard(radius: CGFloat = 22, fill: Double = 0.06) -> some View { modifier(MJCard(radius: radius, fill: fill)) }
}

struct MJPrimaryButtonStyle: ButtonStyle {
    var enabled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(MJ.accent)
                    .opacity(enabled ? (configuration.isPressed ? 0.82 : 1) : 0.35)
            )
            .shadow(color: MJ.blue.opacity(enabled ? 0.28 : 0), radius: 14, y: 6)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
    }
}

struct MJSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(.white.opacity(0.85))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(configuration.isPressed ? 0.12 : 0.07)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }
}

struct MJCircleButton: View {
    let systemName: String
    let action: () -> Void
    var label: String = ""
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName).font(.system(size: 15, weight: .semibold)).foregroundColor(.white.opacity(0.9))
                .frame(width: 40, height: 40)
                .background(Color.white.opacity(0.08)).clipShape(Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text(label))
    }
}

// MARK: - Logo

/// One unified lockup: the MJ badge with the WALLPAPER wordmark.
struct MJLogo: View {
    var compact = false
    var body: some View {
        HStack(spacing: 8) {
            Text("MJ").font(.system(size: compact ? 16 : 19, weight: .black, design: .rounded)).foregroundColor(.white)
                .padding(.horizontal, compact ? 8 : 10).padding(.vertical, compact ? 4 : 6)
                .background(MJ.accentDiagonal).cornerRadius(compact ? 8 : 10)
            Text("WALLPAPER").font(.system(size: compact ? 11 : 13, weight: .bold, design: .rounded)).kerning(2.2)
                .foregroundColor(.white.opacity(0.88))
        }
    }
}

// MARK: - Segmented control

struct MJSegmented: View {
    struct Item: Identifiable { let id: Int; let title: String; var badge: Int? = nil }
    let items: [Item]
    @Binding var selection: Int
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.22)) { selection = item.id }
                } label: {
                    HStack(spacing: 6) {
                        Text(item.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        if let b = item.badge {
                            Text("\(b)").font(.system(size: 11, weight: .bold, design: .rounded))
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Color.white.opacity(selection == item.id ? 0.25 : 0.12)).clipShape(Capsule())
                        }
                    }
                    .foregroundColor(.white.opacity(selection == item.id ? 1 : 0.6))
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(
                        ZStack {
                            if selection == item.id {
                                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MJ.accentDiagonal)
                                    .matchedGeometryEffect(id: "seg", in: ns)
                                    .shadow(color: MJ.blue.opacity(0.3), radius: 8, y: 3)
                            }
                        }
                    )
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 1))
    }
}

// MARK: - Thumbnail

/// Small rounded square that replaces the old circle icon in library rows.
struct ThumbnailView: View {
    @EnvironmentObject var store: AppStore
    let filename: String?
    var side: CGFloat = 52
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(LinearGradient(gradient: Gradient(colors: [MJ.blue.opacity(0.35), MJ.violet.opacity(0.35)]),
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            if let image = image {
                Image(uiImage: image).resizable().scaledToFill().frame(width: side, height: side).clipped()
            } else {
                Image(systemName: "livephoto").font(.system(size: side * 0.4)).foregroundColor(.white.opacity(0.9))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .onAppear(perform: load)
        .onChange(of: filename) { _ in load() }
    }

    private func load() {
        guard let name = filename else { image = nil; return }
        image = nil
        if let cached = ThumbnailCache.shared.image(for: name) {
            image = cached
            return
        }
        let url = store.thumbnailURL(name)
        DispatchQueue.global(qos: .userInitiated).async {
            guard let data = try? Data(contentsOf: url), let img = UIImage(data: data) else { return }
            ThumbnailCache.shared.set(img, for: name)
            DispatchQueue.main.async {
                guard filename == name else { return }
                image = img
            }
        }
    }
}

// MARK: - Misc

struct MJEmptyState: View {
    let icon: String
    let titleKey: String
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 42, weight: .light))
                .foregroundColor(.white.opacity(0.55))
            L(titleKey).font(.system(size: 14)).foregroundColor(.white.opacity(0.55)).multilineTextAlignment(.center)
        }
        .padding(30).frame(maxWidth: .infinity)
    }
}
