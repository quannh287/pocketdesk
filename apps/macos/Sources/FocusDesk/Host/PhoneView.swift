#if os(macOS)
import SwiftUI
import PocketHostFFI

/// Paired phones: connection state, pairing a new one with a QR invite, and revoking.
struct DevicesPage: View {
    @Environment(HostModel.self) private var host
    @State private var forgetting: DeviceRecord?
    @State private var rotating = false
    @State private var forgettingKindle: PanelRecord?

    var body: some View {
        @Bindable var host = host
        Form {
            Section("Điện thoại") {
                ForEach(host.devices, id: \.fp) { phone($0) }
                if host.devices.isEmpty { pairPrompt }
            }
            // Mirrors `device_grant()` in core/crates/host; editable grants come with the grants UI.
            if !host.devices.isEmpty {
                Section {
                    LabeledContent("Xem task, trạng thái focus") { allowed }
                    LabeledContent("Thêm, sửa, chọn task, điều khiển timer") { allowed }
                    LabeledContent("Xoá task") { Text("Hỏi trên Mac").foregroundStyle(Color.fg2) }
                } header: {
                    Text("Quyền của điện thoại")
                } footer: {
                    Text("Lệnh rủi ro cao luôn cần bạn bấm Cho phép trên Mac (ADR 0004).")
                }
            }
            Section {
                ForEach(host.panels, id: \.id) { p in
                    DeviceRow(name: p.name, symbol: "book.closed", detail: Text(verbatim: seen(p)), on: nil) { forgettingKindle = p }
                }
                Button(host.kindleVolume == nil ? "Thêm Kindle" : "Ghép Kindle đang cắm", systemImage: "plus") { host.addKindle() }
            } header: {
                Text("Kindle")
            } footer: {
                Text("Kindle chỉ xem và điều khiển timer, task; không xoá được gì.")
            }
            Section {
                LabeledContent("Khoá của Mac") { Button("Tạo khoá mới…") { rotating = true } }
            } footer: {
                Text("Khoá mới ngắt mọi điện thoại và Kindle; từng máy phải ghép lại.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Thiết bị")
        .navigationSubtitle(host.isConnected ? "\(host.connected.count) đang nối" : "Không có thiết bị nào đang nối")
        .toolbar {
            Button("Ghép điện thoại", systemImage: "plus") { host.pairing = true }.help("Ghép điện thoại")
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
        .sheet(isPresented: $host.pairing) { PairSheet().sheetSurface() }
        // On its own view: two dialogs on one view leave only the last one working.
        .background {
            Color.clear.confirmationDialog("Quên “\(forgetting?.name ?? "")”?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
                Button("Quên thiết bị", role: .destructive) {
                    if let d = forgetting { host.forget(d) }
                    forgetting = nil
                }
            } message: {
                Text("Thiết bị bị ngắt ngay và phải ghép lại bằng lời mời mới.")
            }
        }
        .background {
            Color.clear.confirmationDialog("Tạo khoá mới cho Mac?", isPresented: $rotating) {
                Button("Tạo khoá mới", role: .destructive) { host.newKey() }
            } message: {
                Text("Mac đổi chứng chỉ, quên mọi điện thoại và Kindle đã ghép. Từng máy phải ghép lại.")
            }
        }
    }

    private var allowed: some View {
        Image(systemName: "checkmark").foregroundStyle(Color.positive).accessibilityLabel("Được phép")
    }

    private var pairPrompt: some View {
        HStack(spacing: 14) {
            Image(systemName: "iphone").font(.largeTitle).foregroundStyle(Color.fg3).frame(width: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text("Chưa ghép điện thoại").font(.headline)
                Text("Ghép để xem và điều khiển task của Mac từ điện thoại. Cần cùng Wi-Fi hoặc cáp USB.")
                    .foregroundStyle(Color.fg2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button("Ghép điện thoại") { host.pairing = true }.buttonStyle(.borderedProminent)
        }
        .padding(.vertical, 8)
    }

    private func phone(_ d: DeviceRecord) -> some View {
        DeviceRow(name: d.name, symbol: "iphone", detail: Text(verbatim: HostModel.groups(d.fp)).monospaced(),
                  on: host.connected.contains(d.fp)) { forgetting = d }
    }

    private func seen(_ p: PanelRecord) -> String {
        guard let ms = p.lastSeen else { return String(localized: "chưa thấy kết nối") }
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        return String(localized: "lần cuối \(date.formatted(date: .omitted, time: .shortened))")
    }
}

private struct DeviceRow: View {
    let name: String
    let symbol: String
    let detail: Text
    /// nil when the device keeps no connection to show.
    let on: Bool?
    let forget: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title).foregroundStyle(on == true ? Color.accent : Color.fg2).frame(width: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name).font(.headline)
                detail.font(.caption).foregroundStyle(Color.fg2).textSelection(.enabled)
            }
            Spacer(minLength: 12)
            if let on {
                Circle().fill(on ? Color.positive : Color.fg3).frame(width: 7, height: 7)
                Text(on ? "Đang nối" : "Chưa nối").foregroundStyle(Color.fg2)
            }
            Button("Quên…", action: forget)
        }
        .padding(.vertical, 6)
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
