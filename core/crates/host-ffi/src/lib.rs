//! UniFFI surface for the Mac host engine. The SwiftUI app calls these; it never touches sockets or TLS.

use pocketdesk_host::{HostConfig, HostEngine, HostEvent as Event, KeyStore};
use pocketdesk_session::pair::hex;
use std::sync::Arc;

uniffi::setup_scaffolding!();

#[derive(Debug, uniffi::Error)]
pub enum HostFfiError {
    Failed { reason: String },
}

impl std::fmt::Display for HostFfiError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let HostFfiError::Failed { reason } = self;
        write!(f, "{reason}")
    }
}

fn fail(e: impl std::fmt::Debug) -> HostFfiError {
    HostFfiError::Failed {
        reason: format!("{e:?}"),
    }
}

#[derive(uniffi::Record)]
pub struct DeviceRecord {
    pub id: String,
    pub name: String,
    /// Hex SHA-256 of the phone's certificate.
    pub fp: String,
}

#[derive(uniffi::Enum)]
pub enum HostEvent {
    Paired {
        device: DeviceRecord,
    },
    PairRequested {
        id: u64,
        device: String,
        fp: String,
    },
    ApprovalRequested {
        id: u64,
        device: String,
        module: String,
        action: String,
    },
    Connected {
        fp: String,
    },
    Disconnected {
        fp: String,
    },
    Error {
        message: String,
    },
    StateChanged {
        module: String,
    },
    /// The host rotated its key; every device was unpaired.
    NewKey,
}

#[derive(uniffi::Record)]
pub struct AuditRecord {
    /// Unix ms.
    pub ts: i64,
    /// `local`, `device:<fp>` or `agent:<key>`.
    pub principal: String,
    pub module: String,
    pub action: String,
    pub outcome: String,
    /// Why it failed; `None` when the outcome says enough.
    pub detail: Option<String>,
}

fn to_ffi(e: Event) -> HostEvent {
    match e {
        Event::Paired(d) => HostEvent::Paired {
            device: DeviceRecord {
                id: d.id,
                name: d.name,
                fp: hex(&d.fp),
            },
        },
        Event::PairRequested { id, device, fp } => HostEvent::PairRequested { id, device, fp },
        Event::ApprovalRequested {
            id,
            device,
            module,
            action,
        } => HostEvent::ApprovalRequested {
            id,
            device,
            module,
            action,
        },
        Event::Connected(fp) => HostEvent::Connected { fp },
        Event::Disconnected(fp) => HostEvent::Disconnected { fp },
        Event::Error(message) => HostEvent::Error { message },
        Event::StateChanged(module) => HostEvent::StateChanged { module },
        Event::NewKey => HostEvent::NewKey,
    }
}

/// Implemented by the app; called from a background thread.
#[uniffi::export(with_foreign)]
pub trait HostListener: Send + Sync {
    fn on_event(&self, event: HostEvent);
}

#[derive(uniffi::Record)]
pub struct HostSettings {
    pub dir: String,
    /// Keep the host's TLS key in the macOS Keychain instead of `identity.json`.
    pub use_keychain: bool,
    /// Phone listener port to reach through `adb forward`; 0 turns USB off.
    pub android_usb_port: u16,
}

#[derive(uniffi::Record)]
pub struct PanelRecord {
    pub id: String,
    pub name: String,
    pub created_at: i64,
    /// Epoch ms of the panel's last request since the app started; `None` = not seen yet.
    pub last_seen: Option<i64>,
}

#[derive(uniffi::Record)]
pub struct SnapshotRecord {
    pub rev: u64,
    pub state_json: String,
}

#[derive(uniffi::Object)]
pub struct PocketHost {
    engine: HostEngine,
}

#[uniffi::export(async_runtime = "tokio")]
pub async fn start_host(
    settings: HostSettings,
    listener: Arc<dyn HostListener>,
) -> Result<Arc<PocketHost>, HostFfiError> {
    let cfg = HostConfig {
        dir: settings.dir.into(),
        keys: if settings.use_keychain {
            KeyStore::Keychain(pocketdesk_host::store::ACCOUNT)
        } else {
            KeyStore::File
        },
        interactive: true,
        android_usb_port: (settings.android_usb_port != 0).then_some(settings.android_usb_port),
        // Binds only once a Kindle is added, so a Mac without one opens no port.
        panel_port: Some(pocketdesk_host::panel::DEFAULT_PORT),
        // The only socket this app opens to the internet, and only once a PAT is saved.
        ado_http: Some(pocketdesk_host::UreqHttp::shared()),
    };
    let (engine, mut events) = HostEngine::start(cfg).await.map_err(fail)?;
    tokio::spawn(async move {
        while let Some(e) = events.recv().await {
            listener.on_event(to_ffi(e));
        }
    });
    Ok(Arc::new(PocketHost { engine }))
}

#[uniffi::export(async_runtime = "tokio")]
impl PocketHost {
    pub fn host_id(&self) -> String {
        self.engine.host_id().to_string()
    }

    /// Opens a 2-minute pairing window and returns the invite JSON to show as a QR code.
    pub fn create_invite(&self) -> String {
        self.engine.create_invite().to_json()
    }

    pub fn devices(&self) -> Vec<DeviceRecord> {
        self.engine
            .devices()
            .into_iter()
            .map(|d| DeviceRecord {
                id: d.id,
                name: d.name,
                fp: hex(&d.fp),
            })
            .collect()
    }

    pub async fn forget_device(&self, fp: String) -> Result<(), HostFfiError> {
        let fp = parse_fp(&fp)?;
        self.engine.forget_device(&fp).await;
        Ok(())
    }

    /// New key: a fresh host identity, every phone unpaired and asked to scan a new QR.
    pub async fn new_key(&self) -> Result<(), HostFfiError> {
        self.engine.new_key().await.map_err(fail)
    }

    /// Answers a `PairRequested` or `ApprovalRequested` event.
    pub fn resolve(&self, id: u64, answer: bool) {
        self.engine.resolve(id, answer);
    }

    pub async fn snapshot(&self, module: String) -> Option<SnapshotRecord> {
        self.engine
            .snapshot(&module)
            .await
            .map(|(rev, v)| SnapshotRecord {
                rev,
                state_json: v.to_string(),
            })
    }

    /// Focus statistics as JSON; `tz_ms` is the viewer's UTC offset, which the core has no way to know.
    pub async fn focus_stats(&self, tz_ms: i64) -> String {
        self.engine
            .query("focus", "stats", serde_json::json!({ "tzMs": tz_ms }))
            .await
            .unwrap_or(serde_json::Value::Null)
            .to_string()
    }

    /// Adds a Kindle panel; returns the setup file (JSON with url, pinned cert, token) to copy onto it.
    pub async fn add_panel(
        &self,
        name: String,
        serial: Option<String>,
    ) -> Result<String, HostFfiError> {
        self.engine.add_panel(&name, serial).await.map_err(fail)
    }

    pub fn panels(&self) -> Vec<PanelRecord> {
        self.engine
            .panels()
            .into_iter()
            .map(|(id, name, created_at, last_seen)| PanelRecord {
                id,
                name,
                created_at,
                last_seen,
            })
            .collect()
    }

    pub async fn forget_panel(&self, id: String) -> Result<(), HostFfiError> {
        self.engine.forget_panel(&id).await.map_err(fail)
    }

    /// Newest first.
    pub fn audit(&self, limit: u32) -> Vec<AuditRecord> {
        let s = |v: &serde_json::Value, k: &str| v[k].as_str().unwrap_or_default().to_string();
        self.engine
            .audit(limit as usize)
            .iter()
            .map(|v| AuditRecord {
                ts: v["ts"].as_i64().unwrap_or_default(),
                principal: s(v, "principal"),
                module: s(v, "module"),
                action: s(v, "action"),
                outcome: s(v, "outcome"),
                detail: v["detail"].as_str().map(str::to_string),
            })
            .collect()
    }

    /// The secret an agent needs for the local socket; it is also on disk as `agent-token`.
    pub fn agent_token(&self) -> String {
        self.engine.agent_token().to_string()
    }

    /// Lets agents on this Mac run commands for `minutes`; 0 locks them back to read-only.
    pub fn set_agent_lease(&self, minutes: u32) {
        self.engine.set_agent_lease(minutes);
    }

    /// Epoch ms the agent lease runs to; 0 or in the past means read-only.
    pub fn agent_lease_until(&self) -> i64 {
        self.engine.agent_lease_until()
    }

    /// Lets the lease cover deleting too, so delete stops asking on every command.
    pub fn set_agent_delete(&self, on: bool) {
        self.engine.set_agent_delete(on);
    }

    /// Whether deleting runs without asking; false whenever the lease is off.
    pub fn agent_delete_allowed(&self) -> bool {
        self.engine.agent_delete_allowed()
    }

    pub async fn local_command(
        &self,
        module: String,
        action: String,
        args_json: String,
    ) -> Result<(), HostFfiError> {
        let args = serde_json::from_str(&args_json).map_err(fail)?;
        self.engine
            .local_command(&module, &action, args)
            .await
            .map_err(fail)
    }
}

fn parse_fp(s: &str) -> Result<pocketdesk_session::tls::Fp, HostFfiError> {
    let bytes: Vec<u8> = (0..s.len() / 2)
        .map_while(|i| {
            s.get(i * 2..i * 2 + 2)
                .and_then(|h| u8::from_str_radix(h, 16).ok())
        })
        .collect();
    bytes.try_into().map_err(|_| HostFfiError::Failed {
        reason: "fingerprint must be 64 hex characters".into(),
    })
}
