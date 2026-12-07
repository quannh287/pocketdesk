use serde::{Deserialize, Serialize};
use serde_json::Value;

/// Wire version; bump only when the wire breaks.
pub const PV: u32 = 1;

fn default_pv() -> u32 {
    1
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Panel {
    pub w: u32,
    pub h: u32,
    pub scale: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum AckError {
    Denied,
    Expired,
    Unknown,
    BadArgs,
    Failed,
    /// The target changed since the client last saw it (its `rev` is stale).
    Conflict,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub enum Message {
    // client -> host
    Hello {
        #[serde(default = "default_pv")]
        pv: u32,
        id: String,
        name: String,
        panel: Panel,
        features: Vec<String>,
    },
    Ping {
        t: i64,
    },
    Sync {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        module: Option<String>,
    },
    Cmd {
        id: String,
        module: String,
        action: String,
        #[serde(default)]
        args: Value,
    },
    Pair {
        proof: String,
    },
    Closing,
    // host -> client
    Welcome {
        #[serde(default = "default_pv")]
        pv: u32,
        min: u32,
        host_id: String,
        name: String,
    },
    Pong {
        t: i64,
        mt: i64,
    },
    Snapshot {
        module: String,
        rev: u64,
        host_now: i64,
        state: Value,
    },
    Ack {
        cmd_id: String,
        ok: bool,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        error: Option<AckError>,
    },
    Secret {
        secret_id: String,
        value: String,
        expires_at: i64,
    },
    PairResult {
        ok: bool,
    },
    UpdateRequired {
        message: String,
    },
    /// Unknown `type`: ignored by receivers, never an error.
    #[serde(other)]
    Unknown,
}

pub fn encode_message(m: &Message) -> Vec<u8> {
    // ponytail: JSON for now; swap to a binary codec only if measurements demand it.
    serde_json::to_vec(m).expect("Message always serializes")
}

/// `None` when the payload is not parseable; callers skip it and keep the connection.
pub fn decode_message(payload: &[u8]) -> Option<Message> {
    serde_json::from_slice(payload).ok()
}
