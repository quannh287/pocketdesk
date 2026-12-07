#if os(macOS)
import SwiftUI
import PocketHostFFI

/// Devices window: connection state, the pairing invite as a QR code, and revoking phones.
struct PhoneView: View {
    @Environment(HostModel.self) private var host

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("PocketDesk").font(.app(11)).tracking(1.4).textCase(.uppercase).foregroundStyle(Color.fg2)
                    Text("Điện thoại").font(.app(30, .semibold)).foregroundStyle(Color.fg)
                    HStack(spacing: 8) {
                        Circle().fill(host.isConnected ? Color.positive : Color.fg3).frame(width: 8, height: 8)
                        Text(host.isConnected ? "Đang kết nối" : "Chưa có điện thoại nào kết nối")
                            .font(.app(13)).foregroundStyle(Color.fg2)
                    }
                }

                if let error = host.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.app(12)).foregroundStyle(Color.accent)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.raise, in: .rect(cornerRadius: 10))
                }

                section("Thiết bị đã ghép") {
                    if host.devices.isEmpty {
                        Text("Chưa ghép điện thoại nào.").font(.app(12.5)).foregroundStyle(Color.fg3)
                    }
                    ForEach(host.devices, id: \.fp) { d in
                        HStack {
                            Circle().fill(host.connected.contains(d.fp) ? Color.positive : Color.fg3).frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name).font(.app(14, .medium)).foregroundStyle(Color.fg)
                                Text(HostModel.groups(d.fp)).font(.app(11)).foregroundStyle(Color.fg3)
                            }
                            Spacer()
                            Button("Quên") { host.forget(d) }.buttonStyle(.plain).foregroundStyle(Color.accent)
                        }
                        .padding(12).background(Color.raise, in: .rect(cornerRadius: 12))
                    }
                }

                section("Ghép điện thoại mới") {
                    if let invite = host.invite {
                        InviteCard(invite: invite, expires: host.inviteExpires ?? .now)
                    }
                    Button(host.invite == nil ? "Tạo lời mời" : "Tạo lời mời mới") { host.newInvite() }
                        .buttonStyle(.plain).font(.app(13, .semibold)).foregroundStyle(Color.graphite)
                        .padding(.horizontal, 16).padding(.vertical, 8).background(Color.fg, in: .capsule)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 460, minHeight: 520)
        .background(Color.graphite)
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.app(11)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.fg3)
            content()
        }
    }
}

private struct InviteCard: View {
    let invite: String
    let expires: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                if let img = HostModel.qr(invite) {
                    Image(nsImage: img).interpolation(.none).resizable().frame(width: 200, height: 200)
                        .padding(8).background(.white, in: .rect(cornerRadius: 10))
                }
                VStack(alignment: .leading, spacing: 8) {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let left = max(0, Int(expires.timeIntervalSince(ctx.date)))
                        Text(left > 0 ? "Hết hạn sau \(left / 60):" + String(format: "%02d", left % 60) : "Lời mời đã hết hạn")
                            .font(.app(12, .medium)).foregroundStyle(left > 0 ? Color.accent : Color.fg3)
                    }
                    Text("Điện thoại và Mac cùng Wi-Fi, hoặc nối cáp USB. Mở PocketDesk trên điện thoại rồi dán lời mời.")
                        .font(.app(12)).foregroundStyle(Color.fg2)
                    Button("Sao chép lời mời") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(invite, forType: .string)
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.accent).font(.app(12.5, .medium))
                }
            }
        }
        .padding(14).background(Color.raise, in: .rect(cornerRadius: 12))
    }
}
#endif

#if os(macOS)
struct PhoneMenu: View {
    @Environment(HostModel.self) private var host
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(host.isConnected ? "Điện thoại đang kết nối" : "Chưa có điện thoại kết nối")
        Divider()
        Button("Ghép điện thoại mới…") {
            host.newInvite()
            openWindow(id: "phone")
            NSApp.activate()
        }
        Button("Thiết bị…") {
            openWindow(id: "phone")
            NSApp.activate()
        }
        Divider()
        Button("Thoát PocketDesk") { NSApp.terminate(nil) }
    }
}
#endif
