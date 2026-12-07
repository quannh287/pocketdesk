#if os(iOS)
import SwiftUI

enum PocketTab: Hashable { case focus, todo, host }

/// Phone app: pair once, then Focus / Todo / Host tabs mirroring the Mac.
struct PocketRoot: View {
    @State private var model = PocketModel.launch()
    @State private var tab: PocketTab = {
        switch ProcessInfo.processInfo.environment["POCKET_TAB"] {
        case "todo": .todo
        case "host": .host
        default: .focus
        }
    }()

    var body: some View {
        ZStack {
            Color.graphite.ignoresSafeArea()
            if model.link == .unpaired {
                PairView()
            } else {
                TabView(selection: $tab) {
                    Tab("Focus", systemImage: "timer", value: PocketTab.focus) { PocketFocusView() }
                    Tab("Todo", systemImage: "checklist", value: PocketTab.todo) {
                        PocketTodoView(startFocus: { model.send("startFocus"); tab = .focus })
                    }
                    Tab("Host", systemImage: "desktopcomputer", value: PocketTab.host) { PocketHostView() }
                }
                .tint(Color.amber)
                .safeAreaInset(edge: .top, spacing: 0) { LinkBanner() }
            }
        }
        .environment(model)
        .preferredColorScheme(.dark)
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
            banner("Đang chờ Mac…", color: Color.fg2, pulse: true)
        case .lost:
            banner("Mất kết nối · timer vẫn đếm theo mốc cuối", color: Color.amber, pulse: false)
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
            Image(systemName: "arrow.down.app").font(.system(size: 44, weight: .light)).foregroundStyle(Color.amber)
            Text("Cần cập nhật ứng dụng").font(.app(20, .semibold)).foregroundStyle(Color.fg)
            Text("Mac đang chạy phiên bản giao thức mới hơn. Cập nhật Pocketdesk trên điện thoại để tiếp tục.")
                .font(.app(13)).foregroundStyle(Color.fg2).multilineTextAlignment(.center)
            Text("Giao thức: điện thoại 1 · Mac tối thiểu 2").font(.app(11)).foregroundStyle(Color.fg3)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.ink)
        .preferredColorScheme(.dark)
    }
}

enum PocketFormat {
    /// `mm:ss`, rounded up so a countdown never shows 00:00 early.
    static func clock(_ ms: Int64, countingDown: Bool) -> String {
        let s = countingDown ? Int((Double(ms) / 1000).rounded(.up)) : Int(ms / 1000)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
#endif
