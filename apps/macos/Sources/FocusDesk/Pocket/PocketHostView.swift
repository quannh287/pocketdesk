#if os(iOS)
import SwiftUI

struct PocketHostView: View {
    @Environment(PocketModel.self) private var model
    @State private var confirmsForget = false

    private var statusColor: Color {
        switch model.link { case .connected: Color.positive; case .lost: Color.accent; default: Color.fg3 }
    }

    private var statusText: String {
        switch model.link {
        case .connected: String(localized: "Đã kết nối")
        case .lost: String(localized: "Mất kết nối")
        default: String(localized: "Đang chờ Mac")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Đã ghép").font(.app(11)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.fg2)
                    Text("Host").font(.app(28, .semibold)).foregroundStyle(Color.fg)
                }

                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: "desktopcomputer").font(.system(size: 26, weight: .light)).foregroundStyle(Color.fg)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.host.name).font(.app(16, .semibold)).foregroundStyle(Color.fg)
                            HStack(spacing: 6) {
                                Circle().fill(statusColor).frame(width: 7, height: 7)
                                Text(statusText).foregroundStyle(statusColor)
                                Text(verbatim: "· \(model.host.route)").foregroundStyle(Color.fg2)
                            }
                            .font(.app(12))
                        }
                    }
                    Divider().overlay(Color.fg.opacity(0.07))
                    detail("Vân tay", model.host.fingerprint)
                    detail("Giao thức", "pv \(model.host.pv)")
                    detail("Quyền", String(localized: "Đọc · Thấp (xoá cần Mac xác nhận)"))
                }
                .padding(16)
                .background(Color.raise, in: .rect(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 10) {
                    Text("Sắp có").font(.app(11)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.fg3)
                    soon("speaker.wave.2", "Điều khiển Mac", "Âm lượng, media, khoá màn hình")
                    soon("key", "Kho khoá", "Xem bí mật đã che, reveal có xác nhận")
                    soon("cpu", "Agent", "Duyệt yêu cầu của agent từ điện thoại")
                }

                Button(role: .destructive) { confirmsForget = true } label: {
                    Text("Quên host này").font(.app(14, .medium)).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .glassButton().tint(.red)
                .controlSize(.large)
                .accessibilityIdentifier("host.forget").accessibilityLabel("Quên host này")
            }
            .padding(20)
        }
        .scrollIndicators(.never)
        .background(Color.graphite)
        .confirmationDialog("Quên \(model.host.name)?", isPresented: $confirmsForget, titleVisibility: .visible) {
            Button("Quên host", role: .destructive) { model.forgetHost() }.accessibilityIdentifier("host.forget.confirm")
        } message: { Text("Điện thoại sẽ ngừng nhận kết nối từ Mac này. Muốn dùng lại phải ghép cặp lại.") }
    }

    private func detail(_ k: LocalizedStringKey, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).foregroundStyle(Color.fg2)
            Spacer()
            Text(v).foregroundStyle(Color.fg).multilineTextAlignment(.trailing)
        }
        .font(.app(12.5))
    }

    private func soon(_ icon: String, _ title: LocalizedStringKey, _ sub: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 28).foregroundStyle(Color.fg3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.app(13.5, .medium)).foregroundStyle(Color.fg2)
                Text(sub).font(.app(11.5)).foregroundStyle(Color.fg3)
            }
            Spacer()
        }
        .padding(12)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.fg3.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}
#endif
