#if os(iOS)
import SwiftUI

/// First run: paste the invite the Mac shows (a QR scanner comes later).
struct PairView: View {
    @Environment(PocketModel.self) private var model
    @State private var invite = ""
    @State private var secondsLeft = 102

    private var looksValid: Bool { invite.contains("\"hostId\"") && invite.contains("\"token\"") }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("PocketDesk").font(.app(11)).tracking(1.4).textCase(.uppercase).foregroundStyle(Color.fg2)
                    Text("Ghép với Mac").font(.app(30, .semibold)).foregroundStyle(Color.fg)
                    Text("Chỉ làm một lần. Điện thoại và Mac cần cùng Wi-Fi hoặc nối cáp USB.")
                        .font(.app(13)).foregroundStyle(Color.fg2)
                }

                VStack(alignment: .leading, spacing: 14) {
                    step(1, "Trên Mac, mở PocketDesk → Thiết bị → Ghép điện thoại mới.")
                    step(2, "Sao chép lời mời (JSON) hiện ra, hoặc quét mã QR khi tính năng này có.")
                    step(3, "Dán vào ô bên dưới rồi bấm Ghép.")
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Lời mời").font(.app(11)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.fg3)
                        Spacer()
                        if looksValid {
                            Text("hết hạn sau \(secondsLeft / 60):\(String(format: "%02d", secondsLeft % 60))")
                                .font(.app(11)).foregroundStyle(Color.accent)
                        }
                    }
                    TextEditor(text: $invite)
                        .accessibilityIdentifier("pair.invite").accessibilityLabel("Lời mời")
                        .font(.app(12))
                        .scrollContentBackground(.hidden)
                        .frame(height: 120)
                        .padding(10)
                        .background(Color.raise, in: .rect(cornerRadius: 12))
                        .overlay(alignment: .topLeading) {
                            if invite.isEmpty {
                                Text(verbatim: #"{"hostId":"…","hostFp":"…","token":"…"}"#)
                                    .font(.app(12)).foregroundStyle(Color.fg3).padding(16).allowsHitTesting(false)
                            }
                        }
                    Button { invite = UIPasteboard.general.string ?? invite } label: {
                        Label("Dán từ clipboard", systemImage: "doc.on.clipboard").font(.app(13, .medium))
                    }
                    .foregroundStyle(Color.accent)
                    .accessibilityIdentifier("pair.paste")
                }

                Button { model.link = .waiting } label: {
                    Text("Ghép").fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .glassButton(prominent: true).tint(Color.fg).foregroundStyle(Color.graphite)
                .controlSize(.extraLarge)
                .disabled(!looksValid)
                .accessibilityIdentifier("pair.submit").accessibilityLabel("Ghép")

                Label("Quét mã QR (sắp có)", systemImage: "qrcode.viewfinder")
                    .font(.app(12)).foregroundStyle(Color.fg3)
            }
            .padding(24)
        }
        .scrollIndicators(.never)
        .task {
            while secondsLeft > 0 {
                try? await Task.sleep(for: .seconds(1))
                secondsLeft -= 1
            }
        }
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: "\(n)").font(.app(12, .semibold)).foregroundStyle(Color.onAccent)
                .frame(width: 22, height: 22).background(Color.accent, in: .circle)
            Text(text).font(.app(13)).foregroundStyle(Color.fg)
        }
    }
}
#endif
