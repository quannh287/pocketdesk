#if os(macOS)
import SwiftUI
import PocketHostFFI

/// Paired phones: connection state, pairing a new one with a QR invite, and revoking.
struct DevicesPage: View {
    @Environment(HostModel.self) private var host
    @State private var picked: String?
    @State private var forgetting: DeviceRecord?
    @State private var rotating = false
    @State private var forgettingKindle: PanelRecord?

    var body: some View {
        @Bindable var host = host
        Group {
            if host.devices.isEmpty {
                ContentUnavailableView {
                    Label("Chưa ghép điện thoại", systemImage: "iphone.slash")
                } description: {
                    Text("Ghép để xem và điều khiển task của Mac từ điện thoại. Cần cùng Wi-Fi hoặc cáp USB.")
                } actions: {
                    Button("Ghép điện thoại") { host.pairing = true }.buttonStyle(.borderedProminent)
                }
            } else {
                Table(host.devices, selection: $picked) {
                    TableColumn("Tên") { d in Label(d.name, systemImage: "iphone") }
                    TableColumn("Trạng thái") { d in
                        let on = host.connected.contains(d.fp)
                        Label(on ? "Đang nối" : "Chưa nối", systemImage: "circle.fill")
                            .labelStyle(StatusDot(color: on ? Color.positive : Color.fg3))
                    }
                    .width(min: 100, ideal: 120)
                    TableColumn("Vân tay") { d in Text(HostModel.groups(d.fp)).font(.body.monospaced()).foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle("Thiết bị")
        .navigationSubtitle(host.isConnected ? "\(host.connected.count) đang nối" : "Không có thiết bị nào đang nối")
        .toolbar {
            Button("Khoá mới", systemImage: "key.horizontal") { rotating = true }
            Button(host.kindleVolume == nil ? "Thêm Kindle" : "Ghép Kindle đang cắm", systemImage: host.kindleVolume == nil ? "book.closed" : "book.closed.fill") { host.addKindle() }
            Button("Ghép điện thoại", systemImage: "plus") { host.pairing = true }
        }
        .safeAreaInset(edge: .bottom) {
            if !host.panels.isEmpty { KindleList { forgettingKindle = $0 } }
        }
        .task { host.reloadPanels() }
        .confirmationDialog("Quên “\(forgettingKindle?.name ?? "")”?", isPresented: Binding(get: { forgettingKindle != nil }, set: { if !$0 { forgettingKindle = nil } })) {
            Button("Quên Kindle", role: .destructive) {
                if let p = forgettingKindle { host.forgetKindle(p) }
                forgettingKindle = nil
            }
        } message: {
            Text("Token trong file cài đặt của Kindle hết hiệu lực ngay. Muốn dùng lại thì thêm Kindle mới.")
        }
        .inspector(isPresented: .constant(picked != nil)) {
            if let d = host.devices.first(where: { $0.fp == picked }) {
                DeviceInspector(device: d) { forgetting = d }.inspectorColumnWidth(min: 240, ideal: 280)
            }
        }
        .sheet(isPresented: $host.pairing) { PairSheet() }
        .confirmationDialog("Quên “\(forgetting?.name ?? "")”?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button("Quên thiết bị", role: .destructive) {
                if let d = forgetting { host.forget(d); picked = nil }
                forgetting = nil
            }
        } message: {
            Text("Thiết bị bị ngắt ngay và phải ghép lại bằng lời mời mới.")
        }
        .confirmationDialog("Tạo khoá mới cho Mac?", isPresented: $rotating) {
            Button("Tạo khoá mới", role: .destructive) { host.newKey() }
        } message: {
            Text("Mac đổi chứng chỉ, quên mọi điện thoại và Kindle đã ghép. Từng máy phải ghép lại.")
        }
    }
}

/// Kindle panels (ADR 0016): read and low-risk commands over HTTPS, set up by a file, not a QR.
private struct KindleList: View {
    @Environment(HostModel.self) private var host
    let forget: (PanelRecord) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Kindle", systemImage: "book.closed").font(.headline)
            ForEach(host.panels, id: \.id) { p in
                HStack {
                    Text(p.name)
                    Text(seen(p)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Quên…") { forget(p) }
                }
            }
            Text("Kindle chỉ xem và điều khiển timer, task; không xoá được gì.").font(.callout).foregroundStyle(Color.fg2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }

    private func seen(_ p: PanelRecord) -> String {
        guard let ms = p.lastSeen else { return String(localized: "chưa thấy kết nối") }
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        return String(localized: "lần cuối \(date.formatted(date: .omitted, time: .shortened))")
    }
}

extension DeviceRecord: Identifiable {
    public var id: String { fp }
}

private struct StatusDot: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            configuration.title
        }
    }
}

private struct DeviceInspector: View {
    @Environment(HostModel.self) private var host
    let device: DeviceRecord
    let forget: () -> Void

    var body: some View {
        Form {
            Section("Thiết bị") {
                LabeledContent("Tên", value: device.name)
                LabeledContent("Trạng thái", value: host.connected.contains(device.fp) ? String(localized: "Đang nối") : String(localized: "Chưa nối"))
                LabeledContent("Vân tay") { Text(HostModel.groups(device.fp)).font(.body.monospaced()).textSelection(.enabled) }
            }
            // Mirrors `device_grant()` in core/crates/host; editable grants come with the grants UI.
            Section {
                LabeledContent("Xem task, trạng thái focus") { Image(systemName: "checkmark").foregroundStyle(Color.positive) }
                LabeledContent("Thêm, sửa, chọn task, điều khiển timer") { Image(systemName: "checkmark").foregroundStyle(Color.positive) }
                LabeledContent("Xoá task") { Text("Hỏi trên Mac").foregroundStyle(.secondary) }
            } header: {
                Text("Quyền")
            } footer: {
                Text("Lệnh rủi ro cao luôn cần bạn bấm Cho phép trên Mac (ADR 0004).")
            }
            Section {
                Button("Quên thiết bị…", role: .destructive, action: forget)
            }
        }
        .formStyle(.grouped)
    }
}

/// The invite as a QR code; closes on its own once a phone pairs.
private struct PairSheet: View {
    @Environment(HostModel.self) private var host
    @Environment(\.dismiss) private var dismiss
    @State private var count = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Ghép điện thoại").font(.title2.bold())
            if let invite = host.invite {
                HStack(alignment: .top, spacing: 20) {
                    if let img = HostModel.qr(invite) {
                        Image(nsImage: img).interpolation(.none).resizable().frame(width: 200, height: 200)
                            .padding(8).background(.white, in: .rect(cornerRadius: 10))
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            let left = max(0, Int((host.inviteExpires ?? .now).timeIntervalSince(ctx.date)))
                            Text(left > 0 ? "Hết hạn sau \(left / 60):\(String(format: "%02d", left % 60))" : "Lời mời đã hết hạn")
                                .font(.headline).foregroundStyle(left > 0 ? Color.accent : .secondary)
                        }
                        Text("Điện thoại và Mac cùng Wi-Fi, hoặc nối cáp USB. Mở PocketDesk trên điện thoại, vào Cài đặt › Mac rồi quét mã.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Sao chép lời mời", systemImage: "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(invite, forType: .string)
                        }
                        Button("Tạo lời mời mới", systemImage: "arrow.clockwise") { host.newInvite() }
                    }
                    .frame(width: 260, alignment: .leading)
                }
            }
            HStack {
                Spacer()
                Button("Xong") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .onAppear {
            count = host.devices.count
            host.newInvite()
        }
        .onChange(of: host.devices.count) { _, n in if n > count { dismiss() } }
    }
}

struct PhoneMenu: View {
    @Environment(HostModel.self) private var host
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let f = host.focus
        Text(host.isConnected ? "Điện thoại đang kết nối" : "Chưa có điện thoại kết nối")
        if f.isFocusing {
            Text(f.isRunning ? "\(f.phaseLabel) · \(f.clockText(now: nowMs()))" : "\(f.phaseLabel) · \(f.clockText(now: nowMs())) · tạm dừng")
            Button("Mở Focus") { open("focus") }
        }
        Divider()
        Button("Mở PocketDesk") { open("main") }
        Button("Ghép điện thoại…") {
            host.page = .devices
            host.pairing = true
            open("main")
        }
        // Menu-bar-only mode has no app menu, so this is the only way back to the Settings page.
        Button("Cài đặt…") {
            host.page = .settings
            open("main")
        }
        .keyboardShortcut(",")
        Divider()
        Button("Thoát PocketDesk") { NSApp.terminate(nil) }
    }

    private func open(_ id: String) { openWindow.toFront(id) }
}

extension OpenWindowAction {
    @MainActor func toFront(_ id: String) {
        self(id: id)
        NSApp.activate()
        // activate() is cooperative and a menu bar click does not count, so an open window stayed behind other apps.
        DispatchQueue.main.async {
            guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(id) == true }) else { return }
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
    }
}
#endif
