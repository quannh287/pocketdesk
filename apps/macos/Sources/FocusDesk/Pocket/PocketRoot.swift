#if os(iOS)
import SwiftUI

/// Phone app: pair once, then Tasks (portrait). A running session opens Focus in landscape on top.
struct PocketRoot: View {
    @State private var model = PocketModel.launch()
    @State private var showsSettings = ["host", "pair", "settings"].contains(ProcessInfo.processInfo.environment["POCKET_TAB"])

    var body: some View {
        ZStack {
            Color.graphite.ignoresSafeArea()
            if model.link == .unpaired {
                PairView()
            } else {
                PocketTodoView(showHost: { showsSettings = true })
                    .safeAreaInset(edge: .top, spacing: 0) { LinkBanner() }
            }
        }
        .environment(model)
        .preferredColorScheme(.app)
        .tint(Color.accent)
        .sheet(isPresented: $showsSettings) { PocketSettings().environment(model) }
        .fullScreenCover(isPresented: Binding(get: { model.focus.isFocusing && model.link != .unpaired }, set: { _ in })) {
            PocketFocusView().environment(model)
        }
        .fullScreenCover(isPresented: .constant(model.link == .updateRequired)) { UpdateRequiredView().environment(model) }
        .onAppear { Font.registerAppFont() }
    }
}

/// One line under the status bar when the Mac is not reachable; hidden while connected.
struct LinkBanner: View {
    @Environment(PocketModel.self) private var model

    var body: some View {
        switch model.link {
        case .waiting:
            banner("Đang chờ Mac…", color: Color.fg2, pulse: true).accessibilityIdentifier("link.banner").accessibilityValue("waiting")
        case .lost:
            banner("Mất kết nối · timer vẫn đếm theo mốc cuối", color: Color.accent, pulse: false).accessibilityIdentifier("link.banner").accessibilityValue("lost")
        default:
            EmptyView()
        }
    }

    private func banner(_ text: String, color: Color, pulse: Bool) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
                .phaseAnimator([1.0, 0.35]) { dot, k in dot.opacity(pulse ? k : 1) } animation: { _ in .easeInOut(duration: 1) }
            Text(text).font(.app(12, .medium)).foregroundStyle(color)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(Color.raise)
    }
}

struct UpdateRequiredView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "arrow.down.app").font(.system(size: 44, weight: .light)).foregroundStyle(Color.accent)
            Text("Cần cập nhật ứng dụng").font(.app(20, .semibold)).foregroundStyle(Color.fg)
            Text("Mac đang chạy phiên bản giao thức mới hơn. Cập nhật PocketDesk trên điện thoại để tiếp tục.")
                .font(.app(13)).foregroundStyle(Color.fg2).multilineTextAlignment(.center)
            Text("Giao thức: điện thoại 1 · Mac tối thiểu 2").font(.app(11)).foregroundStyle(Color.fg3)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.ink)
        .preferredColorScheme(.app)
    }
}

enum PocketFormat {
    /// `mm:ss`, rounded up so a countdown never shows 00:00 early.
    static func clock(_ ms: Int64, countingDown: Bool) -> String {
        let s = countingDown ? Int((Double(ms) / 1000).rounded(.up)) : Int(ms / 1000)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

/// Entry point for host info and (re)pairing, opened from the gear in the Tasks header.
struct PocketSettings: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Page] = {
        switch ProcessInfo.processInfo.environment["POCKET_TAB"] {
        case "pair": [.pair]
        case "host": [.host]
        default: []
        }
    }()

    enum Page: Hashable { case host, pair }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 10) {
                row("desktopcomputer", "Host đã ghép", model.host.name, .host)
                row("qrcode.viewfinder", "Ghép với Mac mới", "Dán lời mời từ Mac", .pair)
                ThemePicker().pickerStyle(.segmented).padding(.top, 6)
                Spacer()
            }
            .padding(20)
            .background(Color.graphite)
            .navigationTitle("Cài đặt").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Xong") { dismiss() }.tint(Color.accent).accessibilityIdentifier("settings.close") }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .host: PocketHostView().background(Color.graphite)
                case .pair: PairView().background(Color.graphite)
                }
            }
        }
        .preferredColorScheme(.app)
        .onChange(of: model.link) { _, l in if l == .waiting && path.contains(.pair) { dismiss() } }
    }

    private func row(_ icon: String, _ title: String, _ sub: String, _ page: Page) -> some View {
        Button { path.append(page) } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 20, weight: .light)).foregroundStyle(Color.fg).frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.app(14, .medium)).foregroundStyle(Color.fg)
                    Text(sub).font(.app(11.5)).foregroundStyle(Color.fg2)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(Color.fg3)
            }
            .padding(14).background(Color.raise, in: .rect(cornerRadius: 14)).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(page == .host ? "settings.host" : "settings.pair").accessibilityLabel(title)
    }
}
#endif
