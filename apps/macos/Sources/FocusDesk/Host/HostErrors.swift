#if os(macOS)
import Foundation
import PocketHostFFI

/// The core sends codes, never sentences (ADR 0025); every word the person reads is chosen here.
enum HostErrors {
    static func text(_ error: Error) -> String {
        guard let e = error as? HostFfiError else { return error.localizedDescription }
        switch e {
        case .ack(let code): return text(code)
        case .ado(let kind, _): return text(kind)
        case .jira(let kind, _): return text(kind)
        case .io: return String(localized: "Không đọc hoặc ghi được dữ liệu trên máy")
        case .badInput: return String(localized: "Dữ liệu gửi vào không hợp lệ")
        }
    }

    static func text(_ code: AckCode) -> String {
        switch code {
        case .denied: String(localized: "Lệnh bị từ chối")
        case .expired: String(localized: "Hết thời gian chờ duyệt")
        case .unknown: String(localized: "Lệnh không được hỗ trợ")
        case .badArgs: String(localized: "Lệnh thiếu hoặc sai tham số")
        case .failed: String(localized: "Lệnh không chạy được")
        case .conflict: String(localized: "Task vừa đổi ở nơi khác, xem lại rồi thử lại")
        }
    }

    static func text(_ kind: AdoErrorKind) -> String {
        switch kind {
        case .notConfigured: String(localized: "Chưa kết nối Azure DevOps")
        case .unauthorized: String(localized: "ADO token hết hạn hoặc bị thu hồi")
        case .network: String(localized: "Không nối được Azure DevOps")
        case .http: String(localized: "Azure DevOps trả lỗi")
        case .missing: String(localized: "Không còn thấy work item này trên ADO")
        case .removed: String(localized: "Work item đã bị Removed trên ADO")
        case .changed: String(localized: "ADO đã đổi từ lúc mở bảng; xem lại")
        }
    }

    static func text(_ kind: JiraErrorKind) -> String {
        switch kind {
        case .notConfigured: String(localized: "Chưa kết nối Jira")
        case .unauthorized: String(localized: "Jira token hết hạn hoặc bị thu hồi")
        case .network: String(localized: "Không nối được Jira")
        case .http: String(localized: "Jira hoặc Azure DevOps trả lỗi")
        case .missing: String(localized: "Issue này không còn khớp với bản xem trước")
        case .changed: String(localized: "ADO đã đổi từ lúc xem trước; xem lại")
        case .denied: String(localized: "Lệnh nhập từ Jira bị từ chối")
        }
    }

    /// The banner for a host error, or nil for the retry chatter that fixes itself.
    static func banner(_ kind: HostErrorKind) -> String? {
        switch kind {
        case .saveFailed: String(localized: "Không lưu được dữ liệu")
        case .inviteExpired: String(localized: "Lời mời đã hết hạn")
        case .pairRejected: String(localized: "Bạn đã từ chối ghép thiết bị")
        case .pairFailed: String(localized: "Ghép không thành công")
        case .agentFailed: String(localized: "Không mở được cổng cho agent")
        case .panelFailed: String(localized: "Không mở được cổng cho Kindle")
        case .usbFailed, .lanFailed, .pairRetrying, .sessionEnded: nil
        }
    }
}
#endif
