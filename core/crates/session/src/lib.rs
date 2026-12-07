//! Handshake, keepalive, resync and idempotent commands over any byte stream.
//! TLS and pairing wrap the stream outside this crate's I/O (M3).

mod client;
mod conn;
mod host;
pub mod pair;
pub mod tls;

use std::time::Duration;

pub use client::{run_client, ClientInfo};
pub use host::{Host, HostApp};

/// Silence beyond this closes the stream (docs/protocol.md, Keepalive); also bounds how late a silently dropped link is noticed.
pub const SILENCE: Duration = Duration::from_secs(30);
/// Each ping wakes the phone's Wi-Fi out of power save, so it stays sparse.
pub const PING_EVERY: Duration = Duration::from_secs(10);
/// Wait for each handshake or pairing reply; a peer that is there answers at once.
pub const HANDSHAKE: Duration = Duration::from_secs(5);

#[derive(Debug)]
pub enum Error {
    Closed,
    Timeout,
    Io(std::io::Error),
    Frame(pocketdesk_protocol::FrameError),
    Handshake(&'static str),
    UpdateRequired,
    Tls(String),
    Pairing(&'static str),
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Error::Closed => f.write_str("kết nối đã bị đóng"),
            Error::Timeout => f.write_str("hết thời gian chờ phản hồi"),
            Error::Io(e) => write!(f, "lỗi mạng ({e})"),
            Error::Frame(_) => f.write_str("nhận được dữ liệu không hợp lệ"),
            Error::Handshake(step) => f.write_str(match *step {
                "expected pair" => "thiết bị không gửi yêu cầu ghép (có thể đã ghép từ trước)",
                "expected pairResult" => "Mac không trả lời yêu cầu ghép",
                "expected hello" => "thiết bị không mở đầu đúng giao thức",
                "expected welcome" => "Mac không mở đầu đúng giao thức",
                _ => "bắt tay không thành công",
            }),
            Error::UpdateRequired => f.write_str("cần cập nhật ứng dụng cho cùng phiên bản"),
            Error::Tls(e) => write!(f, "lỗi bảo mật kết nối ({e})"),
            Error::Pairing(code) => f.write_str(match *code {
                "bad proof" => "mã xác thực không khớp",
                "invite already used" => "lời mời đã được dùng",
                "invite expired" => "lời mời đã hết hạn",
                "host rejected the proof" => "Mac từ chối mã xác thực",
                other => other,
            }),
        }
    }
}

pub(crate) fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}
