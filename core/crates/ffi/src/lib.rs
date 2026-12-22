//! FFI surface for the phone-side engine (BoltFFI, ADR 0026). UI code calls these; it never touches sockets or TLS.
//! State crosses the boundary as JSON strings so the native UI owns its own models.

use boltffi::{data, error, export};
use pocketdesk_client::{ClientConfig, ClientEngine, ConnState, ErrorKind, Event, PairedHost};
use pocketdesk_protocol::{AckError, Panel};
use pocketdesk_session::pair::Invite;
use pocketdesk_session::tls::Identity;
use std::future::Future;
use std::sync::{Arc, LazyLock};

boltffi::scaffolding!();

/// BoltFFI has no executor: Kotlin polls the futures, so the engine's tokio tasks need a runtime of their own.
static RT: LazyLock<tokio::runtime::Runtime> = LazyLock::new(|| {
    tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .expect("tokio runtime")
});

/// Polls `f` inside `RT`, so `tokio::spawn`, timers and sockets find their runtime.
async fn on_rt<F: Future>(f: F) -> F::Output {
    let mut f = std::pin::pin!(f);
    std::future::poll_fn(|cx| {
        let _guard = RT.enter();
        f.as_mut().poll(cx)
    })
    .await
}

mod local;
pub use local::{start_local, LocalEngine};

/// Codes, not sentences: the app words each one in its own catalog (ADR 0025).
#[error]
#[derive(Debug)]
pub enum FfiError {
    Io { detail: String },
    BadInput { detail: String },
}

impl std::fmt::Display for FfiError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{self:?}")
    }
}

fn io(e: impl std::fmt::Display) -> FfiError {
    FfiError::Io {
        detail: e.to_string(),
    }
}

fn bad(detail: impl std::fmt::Display) -> FfiError {
    FfiError::BadInput {
        detail: detail.to_string(),
    }
}

#[data]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AckCode {
    Denied,
    Expired,
    Unknown,
    BadArgs,
    Failed,
    Conflict,
}

impl From<AckError> for AckCode {
    fn from(e: AckError) -> Self {
        match e {
            AckError::Denied => AckCode::Denied,
            AckError::Expired => AckCode::Expired,
            AckError::Unknown => AckCode::Unknown,
            AckError::BadArgs => AckCode::BadArgs,
            AckError::Failed => AckCode::Failed,
            AckError::Conflict => AckCode::Conflict,
        }
    }
}

#[data]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ClientErrorKind {
    InviteExpired,
    LanFailed,
    AcceptFailed,
    PairFailed,
    SessionEnded,
    /// `LocalEngine` could not write its list to disk.
    SaveFailed,
}

impl From<ErrorKind> for ClientErrorKind {
    fn from(k: ErrorKind) -> Self {
        match k {
            ErrorKind::InviteExpired => ClientErrorKind::InviteExpired,
            ErrorKind::LanFailed => ClientErrorKind::LanFailed,
            ErrorKind::AcceptFailed => ClientErrorKind::AcceptFailed,
            ErrorKind::PairFailed => ClientErrorKind::PairFailed,
            ErrorKind::SessionEnded => ClientErrorKind::SessionEnded,
        }
    }
}

/// The phone's TLS identity; the app stores it in the OS keystore and passes it back on every start.
#[data]
pub struct IdentityBlob {
    pub cert: Vec<u8>,
    pub key: Vec<u8>,
}

#[export]
pub fn generate_identity() -> Result<IdentityBlob, FfiError> {
    let id = Identity::generate().map_err(io)?;
    Ok(IdentityBlob {
        cert: id.cert_der().to_vec(),
        key: id.key_der().to_vec(),
    })
}

fn focus_state(state_json: &str) -> Result<serde_json::Value, FfiError> {
    serde_json::from_str(state_json).map_err(bad)
}

/// Today and Week for a `focus` snapshot, on this phone's clock (ADR 0032); works offline.
/// `now` is local `yyyy-MM-ddTHH:mm`, `filter` is `auto`, `all`, `office` or `home`.
#[export]
pub fn today_view(state_json: String, now: String, filter: String) -> Result<String, FfiError> {
    pocketdesk_focus::today_view(&focus_state(&state_json)?, &now, &filter)
        .map(|v| v.to_string())
        .ok_or_else(|| bad("today_view"))
}

/// The `batch` ops, as a JSON array, that put one task on `day`, or off the week without one.
#[export]
pub fn plan_day(state_json: String, id: u64, day: Option<String>) -> Result<String, FfiError> {
    let wanted = [pocketdesk_focus::DayMove { id, day }];
    pocketdesk_focus::plan_days(&focus_state(&state_json)?, &wanted)
        .map(|v| v.to_string())
        .ok_or_else(|| bad("plan_day"))
}

#[data]
pub struct PairedHostRecord {
    pub host_id: String,
    pub fp: Vec<u8>,
}

#[data]
pub struct ClientSettings {
    pub id: String,
    pub name: String,
    pub panel_w: u32,
    pub panel_h: u32,
    pub scale: f64,
    pub features: Vec<String>,
    pub identity: IdentityBlob,
    /// 0 picks a free port; USB forwarding needs a fixed one.
    pub port: u16,
    pub host: Option<PairedHostRecord>,
    /// Invite JSON from the QR code, to start pairing right away.
    pub invite_json: Option<String>,
}

#[data]
pub enum ConnectionState {
    Waiting,
    Connected,
    UpdateRequired,
}

#[data]
pub enum ClientEvent {
    Connection {
        state: ConnectionState,
    },
    Snapshot {
        module: String,
    },
    Ack {
        cmd_id: String,
        ok: bool,
        error: Option<AckCode>,
    },
    Paired {
        host: PairedHostRecord,
    },
    /// `detail` is technical English for logs; show text chosen from `kind`.
    Error {
        kind: ClientErrorKind,
        detail: String,
    },
}

#[data]
pub struct MirrorRecord {
    pub rev: u64,
    pub host_now: i64,
    pub state_json: String,
}

/// Implemented by the app; called from a background thread.
#[export]
pub trait ClientListener: Send + Sync {
    fn on_event(&self, event: ClientEvent);
}

fn fp32(v: &[u8]) -> Result<[u8; 32], FfiError> {
    v.try_into()
        .map_err(|_| bad("fingerprint must be 32 bytes"))
}

fn to_ffi(e: Event) -> ClientEvent {
    match e {
        Event::Connection(s) => ClientEvent::Connection {
            state: match s {
                ConnState::Waiting => ConnectionState::Waiting,
                ConnState::Connected => ConnectionState::Connected,
                ConnState::UpdateRequired => ConnectionState::UpdateRequired,
            },
        },
        Event::Snapshot { module } => ClientEvent::Snapshot { module },
        Event::Ack { cmd_id, ok, error } => ClientEvent::Ack {
            cmd_id,
            ok,
            error: error.map(AckCode::from),
        },
        Event::Paired(h) => ClientEvent::Paired {
            host: PairedHostRecord {
                host_id: h.host_id,
                fp: h.fp.to_vec(),
            },
        },
        Event::Error { kind, detail } => ClientEvent::Error {
            kind: kind.into(),
            detail,
        },
    }
}

#[export]
pub struct PocketClient {
    engine: ClientEngine,
}

#[export]
pub async fn start_client(
    settings: ClientSettings,
    listener: Arc<dyn ClientListener>,
) -> Result<PocketClient, FfiError> {
    let host = settings
        .host
        .map(|h| {
            Ok::<_, FfiError>(PairedHost {
                host_id: h.host_id,
                fp: fp32(&h.fp)?,
            })
        })
        .transpose()?;
    let invite = settings
        .invite_json
        .map(|j| Invite::from_json(&j).ok_or_else(|| bad("invalid invite")))
        .transpose()?;
    let cfg = ClientConfig {
        id: settings.id,
        name: settings.name,
        panel: Panel {
            w: settings.panel_w,
            h: settings.panel_h,
            scale: settings.scale,
        },
        features: settings.features,
        identity: Identity::from_der(settings.identity.cert, settings.identity.key),
        port: settings.port,
        host,
        invite,
    };
    let (engine, mut events) = on_rt(ClientEngine::start(cfg)).await.map_err(io)?;
    RT.spawn(async move {
        while let Some(e) = events.recv().await {
            listener.on_event(to_ffi(e));
        }
    });
    Ok(PocketClient { engine })
}

#[export]
impl PocketClient {
    pub fn port(&self) -> u16 {
        self.engine.port()
    }

    /// Queues a command (`args_json` is a JSON value) and returns its id; it survives reconnects until acked.
    pub fn send(
        &self,
        module: String,
        action: String,
        args_json: String,
    ) -> Result<String, FfiError> {
        let args = serde_json::from_str(&args_json).map_err(bad)?;
        Ok(self.engine.send(&module, &action, args))
    }

    pub fn snapshot(&self, module: String) -> Option<MirrorRecord> {
        self.engine.snapshot(&module).map(|m| MirrorRecord {
            rev: m.rev,
            host_now: m.host_now,
            state_json: m.state.to_string(),
        })
    }

    /// Estimated host clock now in ms; timers show `endsAt − host_now_ms()`.
    pub fn host_now_ms(&self) -> i64 {
        self.engine.host_now_ms()
    }

    pub fn paired_host(&self) -> Option<PairedHostRecord> {
        self.engine.paired_host().map(|h| PairedHostRecord {
            host_id: h.host_id,
            fp: h.fp.to_vec(),
        })
    }

    pub fn begin_pairing(&self, invite_json: String) -> Result<(), FfiError> {
        let invite = Invite::from_json(&invite_json).ok_or_else(|| bad("invalid invite"))?;
        self.engine.begin_pairing(invite);
        Ok(())
    }

    pub fn forget_host(&self) {
        self.engine.forget_host();
    }
}
