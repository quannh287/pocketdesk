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

/// Silence beyond this closes the stream (docs/protocol.md, Keepalive).
pub const SILENCE: Duration = Duration::from_secs(5);
pub const PING_EVERY: Duration = Duration::from_secs(2);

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

pub(crate) fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}
