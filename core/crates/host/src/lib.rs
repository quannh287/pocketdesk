//! Mac-side engine: identity, paired devices, the command bus with Focus, and the connection
//! supervisor that finds phones, pairs, dials, and serves one session at a time.

#[cfg(unix)]
#[cfg(feature = "ado")]
mod ado_http;
mod ado_sync;
mod agent;
#[cfg(unix)]
mod agent_ops;
mod ask;
mod audit;
mod icloud;
mod jira_sync;
pub mod panel;
mod sound;
pub mod store;

use ask::{AskApprover, Asker};
use pocketdesk_app::{
    dispatch_shared, App, AuditEntry, AuditSink, FileAudit, Grant, Outcome, Principal, Tier,
};
use pocketdesk_focus::FocusModule;
use pocketdesk_protocol::AckError;
use pocketdesk_session::pair::{hex, host_pair, Invite, PendingInvite, DECLINED};
use pocketdesk_session::tls::{self, Fp, Identity, Trust};
use pocketdesk_session::{Error, Host, HostApp};
use pocketdesk_transport_lan as lan;
use pocketdesk_transport_usb_android as usb;
use serde_json::Value;
use std::collections::HashMap;
use std::io;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::sync::{mpsc, watch, Mutex as AsyncMutex, Notify};
use tokio::task::JoinHandle;
use tokio::time::sleep;

#[cfg(feature = "ado")]
pub use ado_http::UreqHttp;
pub use ado_sync::{PushRow, Settings as AdoSettings};
pub use icloud::{IcloudConfig, IcloudStatus, Keep as IcloudKeep, Side as IcloudSide};
pub use jira_sync::{
    Change as JiraChange, Error as JiraError, Live as JiraLive, Note as JiraNote,
    Outcome as JiraOutcome, Phase as JiraPhase, Rules as JiraRules, Run as JiraRun,
    RunKind as JiraRunKind, Settings as JiraSettings, Ticket as JiraTicket,
};
pub use pocketdesk_ado::{Call as JiraCall, Error as AdoError};
pub use store::{Device, KeyStore};

pub struct HostConfig {
    /// Where identity, devices, saved state and the audit log live.
    pub dir: PathBuf,
    /// Where the host's TLS private key lives; the shipped app uses the Keychain.
    pub keys: KeyStore,
    /// Ask the person at the Mac (via `HostEvent`s answered with `resolve`); `false` refuses approvals and accepts pairing.
    pub interactive: bool,
    /// Phone listener port to reach through `adb forward`; `None` turns USB off.
    pub android_usb_port: Option<u16>,
    /// HTTPS port for Kindle panels (ADR 0016); `None` turns the surface off. Binds only once a panel exists.
    pub panel_port: Option<u16>,
    /// Transport the Azure DevOps client uses; `None` leaves the host with no way out to the
    /// network at all, which is what every test and every unconfigured build wants.
    pub ado_http: Option<Arc<dyn pocketdesk_ado::Http>>,
    /// Where Macs hand their tasks over; `None` leaves the host with no such feature (ADR 0038).
    pub icloud: Option<IcloudConfig>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ErrorKind {
    SaveFailed,
    UsbFailed,
    LanFailed,
    InviteExpired,
    PairRejected,
    PairFailed,
    /// One endpoint was not ready; the invite stays and the next one is tried.
    PairRetrying,
    SessionEnded,
    AgentFailed,
    PanelFailed,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum HostEvent {
    /// A device was paired, or its self-reported name changed; reload the device list.
    Paired(Device),
    /// A phone wants to pair; answer with `resolve(id, ...)`.
    PairRequested {
        id: u64,
        device: String,
        fp: String,
    },
    /// A command above the granted tiers needs a yes or no; answer with `resolve(id, ...)`.
    ApprovalRequested {
        id: u64,
        device: String,
        module: String,
        action: String,
        /// What it touches (task titles, ADO rows), one per line; shown as data.
        detail: Option<String>,
    },
    Connected(String),
    Disconnected(String),
    /// `detail` is technical English for the log; the UI words it from `kind`.
    Error {
        kind: ErrorKind,
        detail: String,
    },
    /// A module's state changed (any principal, or a timer phase); read it with `snapshot`.
    StateChanged(String),
    /// The host rotated its key: every device was unpaired, reload the device list.
    NewKey,
    /// A client asked the host's sound player to act; `args` is JSON (ADR 0029).
    SoundCommand {
        action: String,
        args: String,
    },
    /// An agent asked for something only the host app can do (settings, windows, sound mix);
    /// answer with `answer_app(id, ...)` (ADR 0033).
    AppRequested {
        id: u64,
        action: String,
        args: String,
    },
}

/// A place a phone may be listening: found by mDNS, or supplied (USB forwards, tests).
#[derive(Clone, Debug)]
struct Candidate {
    id: Option<String>,
    pair: bool,
}

struct Inner {
    audit: Arc<dyn AuditSink>,
    /// Shared secret for the local agent socket; holding it proves the caller is this user.
    agent_token: String,
    /// Epoch ms until which an agent may run commands, set by the person at the Mac.
    lease: Mutex<i64>,
    host_id: String,
    keys: KeyStore,
    identity: Mutex<Identity>,
    dir: PathBuf,
    app: Arc<AsyncMutex<App>>,
    devices: Arc<Mutex<Vec<Device>>>,
    asker: Arc<Asker>,
    invite: Mutex<Option<PendingInvite>>,
    candidates: Mutex<HashMap<SocketAddr, Candidate>>,
    events: mpsc::UnboundedSender<HostEvent>,
    wake: Notify,
    /// Any module changed: re-arm the timer deadline and save.
    changed: Notify,
    revoke: watch::Sender<u64>,
    /// Bumped on every module change; panel long-polls wait on it.
    state_rev: watch::Sender<u64>,
    panels: Mutex<Vec<panel::Panel>>,
    panel_port: Option<u16>,
    ado_http: Option<Arc<dyn pocketdesk_ado::Http>>,
    /// Last sprint logged, so an unchanged one does not reprint the tree every round.
    ado_seen: Mutex<Option<u64>>,
    jira: jira_sync::Progress,
    jira_preview: jira_sync::Progress,
    icloud: icloud::Icloud,
    /// Two writers of one state file would share its temp file.
    saving: Mutex<()>,
    panel_added: Notify,
    panel_addr: Mutex<Option<SocketAddr>>,
    /// Panel id → last request, epoch ms. Memory only: it is a liveness hint for the UI.
    panel_seen: Mutex<HashMap<String, i64>>,
    panel_cmds: Mutex<panel::SeenCmds>,
    #[cfg(unix)]
    ops: agent_ops::Ops,
}

pub struct HostEngine {
    inner: Arc<Inner>,
    tasks: Vec<JoinHandle<()>>,
}

impl Drop for HostEngine {
    fn drop(&mut self) {
        for t in &self.tasks {
            t.abort();
        }
    }
}

fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}

/// `HostApp` over the shared `App`. A snapshot is skipped while a command holds the lock;
/// the next one follows when it finishes.
#[derive(Clone)]
struct SharedApp {
    app: Arc<AsyncMutex<App>>,
    inner: Arc<Inner>,
}

impl HostApp for SharedApp {
    fn snapshot(&self, module: &str) -> Option<(u64, Value)> {
        self.app.try_lock().ok()?.snapshot(module)
    }

    fn named(&mut self, peer: &str, name: &str) {
        self.inner.rename(peer, name);
    }

    async fn command(
        &mut self,
        peer: &str,
        module: &str,
        action: &str,
        args: &Value,
    ) -> Result<(), AckError> {
        let who = Principal::Device(peer.into());
        let grant = |a: &App| a.grants.of(&who);
        dispatch_shared(&self.app, &who, module, action, args, &grant)
            .await
            .map(|_| ())
    }
}

/// `deleteTask` is High: granted by name so the bus asks the person instead of refusing outright.
fn device_grant() -> Grant {
    Grant::tiers([Tier::Read, Tier::Low]).command("focus", "deleteTask")
}

impl Inner {
    /// Every host event goes through here, so this is also where the connection ones reach
    /// the log: pairing and link health are not commands and would otherwise leave no trace.
    fn emit(&self, e: HostEvent) {
        let logged = match &e {
            HostEvent::Connected(who) => Some((
                Principal::Device(who.clone()),
                "connected",
                Outcome::Ok,
                None,
            )),
            HostEvent::Disconnected(who) => Some((
                Principal::Device(who.clone()),
                "disconnected",
                Outcome::Ok,
                None,
            )),
            HostEvent::Paired(d) => {
                Some((Principal::Device(hex(&d.fp)), "paired", Outcome::Ok, None))
            }
            HostEvent::NewKey => Some((Principal::LocalUser, "newKey", Outcome::Ok, None)),
            HostEvent::Error { kind, detail } => Some((
                Principal::LocalUser,
                "error",
                Outcome::Failed,
                Some(format!("{kind:?}: {detail}")),
            )),
            _ => None,
        };
        if let Some((principal, action, outcome, detail)) = logged {
            self.audit.record(AuditEntry {
                ts: now_ms(),
                principal,
                module: "session".into(),
                action: action.into(),
                outcome,
                detail,
            });
        }
        let _ = self.events.send(e);
    }

    fn fail(&self, kind: ErrorKind, detail: impl std::fmt::Display) {
        self.emit(HostEvent::Error {
            kind,
            detail: detail.to_string(),
        });
    }

    fn save_module(&self, name: &str, value: &Value) -> io::Result<()> {
        let _one = self.saving.lock().unwrap();
        store::write_atomic(
            &self.dir.join(format!("{name}.json")),
            value.to_string().as_bytes(),
        )
    }

    fn save_devices(&self) {
        let list = self.devices.lock().unwrap().clone();
        if let Err(e) = store::save_devices(&self.dir, &list) {
            self.fail(ErrorKind::SaveFailed, format!("devices: {e}"));
        }
    }

    /// A phone reports its own name on every `hello`; the UI shows that instead of the pairing id.
    fn rename(&self, peer: &str, name: &str) {
        if name.is_empty() {
            return;
        }
        let device = {
            let mut devices = self.devices.lock().unwrap();
            let Some(d) = devices.iter_mut().find(|d| hex(&d.fp) == peer) else {
                return;
            };
            if d.name == name {
                return;
            }
            d.name = name.to_string();
            d.clone()
        };
        self.save_devices();
        self.emit(HostEvent::Paired(device));
    }

    fn paired_fps(&self) -> Vec<Fp> {
        self.devices.lock().unwrap().iter().map(|d| d.fp).collect()
    }

    fn has_device(&self, fp: &Fp) -> bool {
        self.devices.lock().unwrap().iter().any(|d| d.fp == *fp)
    }

    /// USB (loopback) first, then IPv4: link-local IPv6 addresses need a scope the dialer does not have.
    fn candidate_addrs(&self, pair_only: bool) -> Vec<(SocketAddr, Candidate)> {
        let mut v: Vec<_> = self
            .candidates
            .lock()
            .unwrap()
            .iter()
            .filter(|(_, c)| !pair_only || c.pair)
            .map(|(a, c)| (*a, c.clone()))
            .collect();
        v.sort_by_key(|(a, _)| (!a.ip().is_loopback(), !a.is_ipv4()));
        v
    }
}

impl Inner {
    /// Revokes a device: grants are dropped and a live session from it ends.
    async fn forget_device(&self, fp: &Fp) {
        self.devices.lock().unwrap().retain(|d| d.fp != *fp);
        self.save_devices();
        self.app
            .lock()
            .await
            .grants
            .revoke(&Principal::Device(hex(fp)));
        self.revoke.send_modify(|g| *g += 1);
    }

    /// New key: a fresh TLS identity, no paired devices and no Kindle panels. Every phone must scan a new QR,
    /// which is the blunt revocation — use `forget_device` to drop one phone.
    async fn new_key(&self) -> io::Result<()> {
        let identity = Identity::generate().map_err(|e| io::Error::other(format!("{e:?}")))?;
        store::save_identity(&self.dir, &self.host_id, &identity, self.keys)?;
        *self.identity.lock().unwrap() = identity;
        let dropped: Vec<Device> = std::mem::take(&mut *self.devices.lock().unwrap());
        self.save_devices();
        *self.invite.lock().unwrap() = None;
        // Panels pinned the old certificate, so their setup files are dead too; drop their tokens.
        let panels: Vec<panel::Panel> = std::mem::take(&mut *self.panels.lock().unwrap());
        panel::save(&self.dir, &[])?;
        {
            let mut app = self.app.lock().await;
            for d in &dropped {
                app.grants.revoke(&Principal::Device(hex(&d.fp)));
            }
            for p in &panels {
                app.grants.revoke(&p.principal());
            }
        }
        // Wakes `try_session`, which now finds no paired device and ends the live session.
        self.revoke.send_modify(|g| *g += 1);
        self.emit(HostEvent::NewKey);
        Ok(())
    }

    /// `(id, name, created_at, last_seen)`; tokens never leave the engine after `add_panel`.
    fn panels(&self) -> Vec<PanelRow> {
        let seen = self.panel_seen.lock().unwrap();
        self.panels
            .lock()
            .unwrap()
            .iter()
            .map(|p| {
                (
                    p.id.clone(),
                    p.name.clone(),
                    p.created_at,
                    seen.get(&p.id).copied(),
                )
            })
            .collect()
    }

    /// Revokes a panel: its token stops working on the next request.
    async fn forget_panel(&self, id: &str) -> io::Result<()> {
        let gone = {
            let mut list = self.panels.lock().unwrap();
            let gone: Vec<_> = list.iter().filter(|p| p.id == id).cloned().collect();
            list.retain(|p| p.id != id);
            panel::save(&self.dir, &list)?;
            gone
        };
        let mut app = self.app.lock().await;
        for p in &gone {
            app.grants.revoke(&p.principal());
        }
        drop(app);
        self.audit_local("panel", "forgetPanel");
        Ok(())
    }
}

/// `(id, name, created_at, last_seen)`; tokens never leave the engine after `add_panel`.
pub type PanelRow = (String, String, i64, Option<i64>);

impl HostEngine {
    pub async fn start(
        cfg: HostConfig,
    ) -> io::Result<(HostEngine, mpsc::UnboundedReceiver<HostEvent>)> {
        std::fs::create_dir_all(&cfg.dir)?;
        let (host_id, identity) = store::load_or_create_identity(&cfg.dir, cfg.keys)?;
        let devices = store::load_devices(&cfg.dir);

        let audit = Arc::new(FileAudit::open(&cfg.dir.join("audit.jsonl"))?);
        let devices = Arc::new(Mutex::new(devices));
        let (events, rx) = mpsc::unbounded_channel();
        let asker = Asker::new(events.clone(), devices.clone(), cfg.interactive);
        let (mut app, mut app_updates) =
            App::new(Box::new(AskApprover(asker.clone())), audit.clone());
        let mut focus = FocusModule::new(Arc::new(now_ms));
        if let Some(saved) = store::read_json(&cfg.dir.join("focus.json")) {
            focus.restore(&saved);
        }
        app.register(Box::new(focus));
        // No state of its own; registered only so `apply` has a `Tier::Top` to dispatch against
        // (ADR 0024).
        app.register(Box::new(jira_sync::JiraModule));
        let to_player = events.clone();
        app.register(Box::new(sound::SoundModule::new(Box::new(
            move |action, args| {
                let _ = to_player.send(HostEvent::SoundCommand {
                    action: action.into(),
                    args: args.to_string(),
                });
            },
        ))));
        for d in devices.lock().unwrap().iter() {
            app.grants
                .set(Principal::Device(hex(&d.fp)), device_grant());
        }
        let panels = panel::load(&cfg.dir);
        for p in &panels {
            app.grants.set(p.principal(), panel::grant());
        }
        let app = Arc::new(AsyncMutex::new(app));

        let agent_token = agent_token(&cfg.dir);
        let inner = Arc::new(Inner {
            audit,
            agent_token,
            lease: Mutex::new(0),
            host_id,
            keys: cfg.keys,
            identity: Mutex::new(identity),
            dir: cfg.dir,
            app: app.clone(),
            devices,
            asker,
            invite: Mutex::new(None),
            candidates: Mutex::new(HashMap::new()),
            events,
            wake: Notify::new(),
            changed: Notify::new(),
            revoke: watch::channel(0).0,
            state_rev: watch::channel(0).0,
            panels: Mutex::new(panels),
            panel_port: cfg.panel_port,
            ado_http: cfg.ado_http,
            ado_seen: Mutex::new(None),
            jira: Default::default(),
            jira_preview: Default::default(),
            icloud: icloud::Icloud::new(cfg.icloud),
            saving: Mutex::new(()),
            panel_added: Notify::new(),
            panel_addr: Mutex::new(None),
            panel_seen: Mutex::new(HashMap::new()),
            panel_cmds: Mutex::new(Default::default()),
            #[cfg(unix)]
            ops: Default::default(),
        });
        let host = Host::new(
            SharedApp {
                app,
                inner: inner.clone(),
            },
            inner.host_id.clone(),
            "Pocketdesk",
        );
        // Tee module updates: the Mac UI hears every change, the phone session gets its own copy.
        let (fwd, updates) = mpsc::unbounded_channel();
        let tee = inner.clone();
        let mut tasks = vec![
            tokio::spawn(async move {
                while let Some(m) = app_updates.recv().await {
                    tee.emit(HostEvent::StateChanged(m.clone()));
                    tee.changed.notify_one();
                    tee.state_rev.send_modify(|n| *n += 1);
                    let _ = fwd.send(m);
                }
            }),
            tokio::spawn(timekeeper(inner.clone())),
            tokio::spawn(icloud::watch(inner.clone())),
            tokio::spawn(supervise(inner.clone(), host, updates)),
        ];
        if let Some(port) = cfg.android_usb_port {
            tasks.push(tokio::spawn(usb_loop(inner.clone(), port)));
        }
        // Opening the app is the other natural moment: the sprint moved while you were away.
        ado_sync::spawn(&inner);
        #[cfg(unix)]
        tasks.push(tokio::spawn(agent::serve(inner.clone())));
        if let Some(port) = cfg.panel_port {
            tasks.push(tokio::spawn(panel::serve(inner.clone(), port)));
        }
        Ok((HostEngine { inner, tasks }, rx))
    }

    pub fn host_id(&self) -> &str {
        &self.inner.host_id
    }

    pub fn dir(&self) -> &Path {
        &self.inner.dir
    }

    /// Opens a pairing window (2 minutes) and returns the invite to show as a QR code.
    pub fn create_invite(&self) -> Invite {
        let invite = Invite::new(
            self.inner.host_id.clone(),
            self.inner.identity.lock().unwrap().fp(),
        );
        *self.inner.invite.lock().unwrap() = Some(PendingInvite::new(invite.clone()));
        self.inner.wake.notify_one();
        invite
    }

    pub fn devices(&self) -> Vec<Device> {
        self.inner.devices.lock().unwrap().clone()
    }

    /// Revokes a device: grants are dropped and a live session from it ends.
    pub async fn forget_device(&self, fp: &Fp) {
        self.inner.forget_device(fp).await
    }

    /// See `Inner::new_key`.
    pub async fn new_key(&self) -> io::Result<()> {
        self.inner.new_key().await
    }

    /// Answers an `AppRequested` event: `{"ok": …}` or `{"error": …}`.
    #[cfg(unix)]
    pub fn answer_app(&self, id: u64, reply: Value) {
        self.inner.ops.answer(id, reply);
    }

    /// Answers a `PairRequested` or `ApprovalRequested` event.
    pub fn resolve(&self, id: u64, answer: bool) {
        self.inner.asker.resolve(id, answer);
    }

    /// Runs a command as the local user (the host's own UI).
    pub async fn local_command(
        &self,
        module: &str,
        action: &str,
        args: Value,
    ) -> Result<(), AckError> {
        self.inner
            .app
            .lock()
            .await
            .dispatch(&Principal::LocalUser, module, action, &args)
            .await
    }

    pub async fn snapshot(&self, module: &str) -> Option<(u64, Value)> {
        self.inner.app.lock().await.snapshot(module)
    }

    /// The saved Azure DevOps connection; never the token itself.
    pub fn ado_settings(&self) -> AdoSettings {
        ado_sync::settings(&self.inner.dir, self.inner.keys)
    }

    /// Saves the connection. An empty `pat` keeps the stored one, so editing the project does
    /// not make the person retype the token.
    pub fn set_ado_config(&self, s: &AdoSettings, pat: &str) -> io::Result<()> {
        ado_sync::save(&self.inner.dir, self.inner.keys, s, pat)
    }

    pub fn clear_ado_config(&self) {
        ado_sync::clear(&self.inner.dir, self.inner.keys);
    }

    /// Pulls the current sprint in; returns how many items came back.
    pub async fn ado_sync(&self) -> Result<usize, pocketdesk_ado::Error> {
        ado_sync::sync(&self.inner).await
    }

    /// The rows the end-of-day sheet should offer.
    pub async fn ado_pending(&self) -> Vec<Value> {
        ado_sync::pending(&self.inner).await
    }

    /// Writes the confirmed rows back, one at a time; one result per row, in order.
    pub async fn ado_push(&self, rows: Vec<PushRow>) -> Vec<Value> {
        ado_sync::push(&self.inner, rows).await
    }

    pub fn icloud_enabled(&self) -> bool {
        icloud::enabled(&self.inner)
    }

    pub fn icloud_status(&self) -> IcloudStatus {
        icloud::status(&self.inner)
    }

    /// Turns sharing through iCloud Drive on or off and runs the first pass.
    pub async fn set_icloud(&self, on: bool) -> io::Result<()> {
        icloud::set_enabled(&self.inner, on).await
    }

    /// Answers `IcloudStatus::Conflict`; the copy not kept goes to `backups/`.
    pub async fn resolve_icloud(&self, keep: IcloudKeep) {
        icloud::resolve(&self.inner, keep).await
    }

    /// The saved Jira connection; never the token itself.
    pub fn jira_settings(&self) -> JiraSettings {
        jira_sync::settings(&self.inner.dir, self.inner.keys)
    }

    /// Saves the connection. An empty `token` keeps the stored one.
    pub fn set_jira_config(&self, s: &JiraSettings, token: &str) -> io::Result<()> {
        jira_sync::save(&self.inner.dir, self.inner.keys, s, token)
    }

    pub fn clear_jira_config(&self) {
        jira_sync::clear(&self.inner.dir, self.inner.keys);
    }

    /// The rows the "Nhập từ Jira" sheet should offer: creates, updates with something to write,
    /// and items finished on ADO that Jira changed (held, never written).
    pub async fn jira_preview(&self) -> Result<Vec<Value>, JiraError> {
        jira_sync::preview(&self.inner).await
    }

    /// Writes the confirmed rows (by `key`, from a fresh `jira_preview`) — or, with `dry_run`,
    /// builds the same report without sending anything — and pulls ADO once afterward so a
    /// created item shows up in Focus right away. Returns the saved run's id alongside the
    /// per-key results (ADR 0027).
    pub async fn jira_apply(&self, keys: Vec<String>, dry_run: bool) -> (u64, Vec<Value>) {
        jira_sync::apply(&self.inner, &keys, dry_run).await
    }

    /// Proves the Jira token, the PAT and every path an import writes; the Jira account's name.
    pub async fn jira_check(&self) -> Result<String, JiraError> {
        jira_sync::check(&self.inner).await
    }

    /// A dry run over everything `jira_preview` would offer, with a single scan.
    pub async fn jira_dry_run(&self) -> (u64, Vec<Value>) {
        jira_sync::dry_run(&self.inner).await
    }

    /// The run in flight, issue by issue.
    pub fn jira_progress(&self) -> JiraLive {
        jira_sync::progress(&self.inner)
    }

    /// The scan behind a `jira_preview` in flight.
    pub fn jira_preview_progress(&self) -> JiraLive {
        jira_sync::preview_progress(&self.inner)
    }

    /// Stops the running apply after the ticket in flight.
    pub fn jira_cancel(&self) {
        jira_sync::cancel(&self.inner);
    }

    /// Re-applies only the tickets `run_id` marked failed, as its own new run.
    pub async fn jira_retry_failed(&self, run_id: u64) -> (u64, Vec<Value>) {
        jira_sync::retry_failed(&self.inner, run_id).await
    }

    /// Every kept run for this connection, newest first.
    pub fn jira_runs(&self) -> Vec<JiraRun> {
        jira_sync::runs(&self.inner.dir)
    }

    /// The Jira/ADO option lists for the Mappings screen; cached on disk until `refresh`.
    pub async fn jira_catalog(&self, refresh: bool) -> Result<Value, JiraError> {
        jira_sync::catalog(&self.inner, refresh).await
    }

    pub fn jira_default_rules(&self) -> JiraRules {
        jira_sync::default_rules()
    }

    pub fn jira_rules(&self) -> JiraRules {
        jira_sync::rules(&self.inner.dir)
    }

    pub fn set_jira_rules(&self, r: &JiraRules) -> io::Result<()> {
        jira_sync::save_rules(&self.inner.dir, r)
    }

    /// `id`'s ADO revisions, each tagged whether this host's own write ledger says it was a sync
    /// write or someone editing the item directly.
    pub async fn jira_item_history(&self, id: u64) -> Result<Vec<Value>, JiraError> {
        jira_sync::item_history(&self.inner, id).await
    }

    /// Local read-only extras from a module (focus stats); see `Module::query`.
    pub async fn query(&self, module: &str, name: &str, args: Value) -> Option<Value> {
        self.inner.app.lock().await.query(module, name, &args)
    }

    /// The newest `limit` audit entries, newest first.
    pub fn audit(&self, limit: usize) -> Vec<Value> {
        audit::tail(&self.inner.dir.join("audit.jsonl"), limit)
    }

    /// The secret an agent on this Mac needs for the local socket; also on disk as `agent-token`.
    pub fn agent_token(&self) -> &str {
        &self.inner.agent_token
    }

    /// Lets agents run commands for `minutes`; 0 ends the lease now. It covers deleting
    /// tasks here; what leaves the Mac still asks every time.
    pub fn set_agent_lease(&self, minutes: u32) {
        let until = if minutes == 0 {
            0
        } else {
            now_ms() + minutes as i64 * 60_000
        };
        *self.inner.lease.lock().unwrap() = until;
        self.inner.audit.record(AuditEntry {
            ts: now_ms(),
            principal: Principal::LocalUser,
            module: "agent".into(),
            action: if until == 0 {
                "lockAgent"
            } else {
                "leaseAgent"
            }
            .into(),
            outcome: Outcome::Ok,
            detail: None,
        });
    }

    /// Epoch ms the agent lease runs to; 0 or past means agents may only read.
    pub fn agent_lease_until(&self) -> i64 {
        self.inner.lease_until()
    }

    /// Creates a Kindle panel and returns the setup file to copy onto it (url, pinned cert, token).
    /// Only the person at the Mac calls this; agents and devices have no route to it.
    pub async fn add_panel(&self, name: &str, serial: Option<String>) -> io::Result<String> {
        let port = self
            .inner
            .panel_port
            .ok_or_else(|| io::Error::other("Kindle panel is off"))?;
        let serial = serial.filter(|s| !s.is_empty());
        let p = panel::new_panel(name, serial);
        let addr = SocketAddr::new(panel::lan_ip()?, port);
        let replaced: Vec<panel::Panel> = {
            let mut list = self.inner.panels.lock().unwrap();
            let (old, keep) = list
                .drain(..)
                .partition(|q| p.serial.is_some() && q.serial == p.serial);
            *list = keep;
            list.push(p.clone());
            panel::save(&self.inner.dir, &list)?;
            old
        };
        {
            let mut app = self.inner.app.lock().await;
            for q in &replaced {
                app.grants.revoke(&q.principal());
            }
            app.grants.set(p.principal(), panel::grant());
        }
        self.inner.audit_local("panel", "addPanel");
        self.inner.panel_added.notify_one();
        let cert = self.inner.identity.lock().unwrap().cert_der().to_vec();
        Ok(panel::setup_json(&p, addr, &cert))
    }

    pub fn panels(&self) -> Vec<PanelRow> {
        self.inner.panels()
    }

    /// Revokes a panel: its token stops working on the next request.
    pub async fn forget_panel(&self, id: &str) -> io::Result<()> {
        self.inner.forget_panel(id).await
    }

    /// Where the panel surface listens, once it has bound (tests use port 0).
    pub fn panel_addr(&self) -> Option<SocketAddr> {
        *self.inner.panel_addr.lock().unwrap()
    }

    /// Adds an endpoint where a phone may be listening (a USB forward, or a fixed test address).
    pub fn add_candidate(&self, addr: SocketAddr, pair: bool) {
        self.inner
            .candidates
            .lock()
            .unwrap()
            .insert(addr, Candidate { id: None, pair });
        self.inner.wake.notify_one();
    }
}

/// Without the socket the agent surface is simply off; a Mac that cannot write its own data dir
/// has worse problems, and the UI shows the token as empty.
#[cfg(unix)]
fn agent_token(dir: &Path) -> String {
    agent::load_or_create_token(dir).unwrap_or_default()
}

#[cfg(not(unix))]
fn agent_token(_dir: &Path) -> String {
    String::new()
}

/// Ticks timers and saves changed state; wakes only at the next deadline or on a change, never on a fixed beat.
async fn timekeeper(inner: Arc<Inner>) {
    let mut saved: HashMap<String, u64> = HashMap::new();
    let mut round: Option<u64> = None;
    loop {
        let (state, wait, now_round) = {
            let mut app = inner.app.lock().await;
            app.tick(now_ms());
            let r = app.snapshot("focus").and_then(|(_, v)| v["round"].as_u64());
            (app.persisted(), app.next_wake(now_ms()), r)
        };
        // A finished round is the natural moment to pull: you are on a break and about to pick
        // the next task. Spawned, so ADO's latency never reaches the timer loop.
        if now_round.is_some_and(|r| round.is_some_and(|p| r > p)) {
            ado_sync::spawn(&inner);
        }
        round = now_round;
        for (name, rev, value) in state {
            if saved.get(&name) == Some(&rev) {
                continue;
            }
            match inner.save_module(&name, &value) {
                Ok(()) => {
                    saved.insert(name, rev);
                }
                Err(e) => inner.fail(ErrorKind::SaveFailed, format!("{name}: {e}")),
            }
        }
        match wait {
            Some(d) => {
                tokio::select! {
                    _ = sleep(d) => {}
                    _ = inner.changed.notified() => {}
                }
            }
            None => inner.changed.notified().await,
        }
    }
}

/// Turns adb sightings into candidates. A forward gives no `pair` flag, so it is offered for pairing too.
async fn usb_loop(inner: Arc<Inner>, port: u16) {
    let (tx, mut rx) = mpsc::unbounded_channel();
    tokio::spawn(usb::watch(usb::Adb::locate(), port, tx));
    while let Some(e) = rx.recv().await {
        match e {
            usb::UsbEvent::Up { serial, addr } => {
                inner.candidates.lock().unwrap().insert(
                    addr,
                    Candidate {
                        id: Some(format!("usb:{serial}")),
                        pair: true,
                    },
                );
                inner.wake.notify_one();
            }
            usb::UsbEvent::Down { serial } => {
                let id = format!("usb:{serial}");
                inner
                    .candidates
                    .lock()
                    .unwrap()
                    .retain(|_, c| c.id.as_deref() != Some(&id));
            }
            usb::UsbEvent::Error(m) => inner.fail(ErrorKind::UsbFailed, m),
        }
    }
}

async fn next_browse(b: &mut Option<lan::Browser>) -> Option<lan::Found> {
    match b {
        Some(b) => b.events.recv().await,
        None => std::future::pending().await,
    }
}

async fn supervise(
    inner: Arc<Inner>,
    mut host: Host<SharedApp>,
    mut updates: mpsc::UnboundedReceiver<String>,
) {
    let mut browser = match lan::browse() {
        Ok(b) => Some(b),
        Err(e) => {
            inner.fail(ErrorKind::LanFailed, format!("mDNS browse: {e}"));
            None
        }
    };
    let mut failing_since: Option<Instant> = None;
    loop {
        // Retry every second, then 5 s after 10 s and 30 s after a minute without a session;
        // an mDNS or USB sighting wakes the loop, so a long nap costs nothing but radio wakeups.
        let idle = failing_since.map_or(Duration::ZERO, |t| t.elapsed());
        let interval = match idle.as_secs() {
            0..=9 => 1,
            10..=59 => 5,
            _ => 30,
        };
        tokio::select! {
            Some(found) = next_browse(&mut browser) => match found {
                lan::Found::Up(d) => {
                    inner.candidates.lock().unwrap().insert(d.addr, Candidate { id: Some(d.id), pair: d.pair });
                }
                lan::Found::Down(id) => {
                    inner.candidates.lock().unwrap().retain(|_, c| c.id.as_deref() != Some(&id));
                }
            },
            _ = inner.wake.notified() => {}
            _ = sleep(Duration::from_secs(interval)) => {}
        }
        // Changes made while no session was running are covered by the full snapshot a new session sends.
        while updates.try_recv().is_ok() {}

        if try_pair(&inner).await {
            continue;
        }
        if try_session(&inner, &mut host, &mut updates).await {
            failing_since = None;
        } else {
            failing_since.get_or_insert_with(Instant::now);
        }
    }
}

/// Returns true if a pairing happened.
async fn try_pair(inner: &Arc<Inner>) -> bool {
    let taken = inner.invite.lock().unwrap().take();
    let Some(mut pending) = taken else {
        return false;
    };
    if now_ms() > pending.invite().expires_at {
        inner.fail(ErrorKind::InviteExpired, "invite expired");
        return false;
    }
    for (addr, cand) in inner.candidate_addrs(true) {
        let Ok(tcp) = lan::dial(addr).await else {
            continue;
        };
        // The phone is not known yet; the proof binds its fingerprint instead.
        let me = inner.identity.lock().unwrap().clone();
        let Ok((stream, phone_fp)) = tls::connect(tcp, &me, Trust::Any).await else {
            continue;
        };
        let label = cand
            .id
            .clone()
            .unwrap_or_else(|| hex(&phone_fp)[..8].to_string());
        match host_pair(
            stream,
            &mut pending,
            &phone_fp,
            inner.asker.confirm_pairing(&label, &hex(&phone_fp)),
        )
        .await
        {
            Ok(()) => {
                let id = label;
                let device = Device {
                    id: id.clone(),
                    name: id,
                    fp: phone_fp,
                };
                {
                    // Re-pairing the same phone (after a new key) replaces its row, never adds a second.
                    let mut devices = inner.devices.lock().unwrap();
                    devices.retain(|d| d.fp != phone_fp);
                    devices.push(device.clone());
                }
                inner.save_devices();
                inner
                    .app
                    .lock()
                    .await
                    .grants
                    .set(Principal::Device(hex(&phone_fp)), device_grant());
                inner.emit(HostEvent::Paired(device));
                return true;
            }
            // A correct proof burns the token, so declining ends the invite.
            Err(Error::Pairing(DECLINED)) => {
                inner.fail(ErrorKind::PairRejected, "declined at the Mac");
                return false;
            }
            // A wrong proof only spends a try: keep going, because the phone that scanned the QR
            // may be the next endpoint and a LAN peer must not be able to stand in front of it.
            Err(e @ Error::Pairing(_)) => inner.fail(ErrorKind::PairFailed, e),
            // Phone not ready (USB forward up before the invite reached it): keep the invite, try the next endpoint.
            Err(e) => inner.fail(ErrorKind::PairRetrying, format!("{addr}: {e}")),
        }
    }
    if !pending.spent() {
        *inner.invite.lock().unwrap() = Some(pending);
    }
    false
}

/// Dials known phones; returns true if a session ran.
async fn try_session(
    inner: &Arc<Inner>,
    host: &mut Host<SharedApp>,
    updates: &mut mpsc::UnboundedReceiver<String>,
) -> bool {
    let fps = inner.paired_fps();
    if fps.is_empty() {
        return false;
    }
    for (addr, _) in inner.candidate_addrs(false) {
        let Ok(tcp) = lan::dial(addr).await else {
            continue;
        };
        let me = inner.identity.lock().unwrap().clone();
        let Ok((stream, peer)) = tls::connect(tcp, &me, Trust::Only(fps.clone())).await else {
            continue;
        };
        let who = hex(&peer);
        inner.emit(HostEvent::Connected(who.clone()));
        let mut rev = inner.revoke.subscribe();
        let revoked = async {
            while inner.has_device(&peer) {
                if rev.changed().await.is_err() {
                    return;
                }
            }
        };
        let res: Result<(), Error> = tokio::select! {
            r = host.serve(stream, &who, updates) => r,
            _ = revoked => Err(Error::Closed),
        };
        if let Err(e) = res {
            if !matches!(e, Error::Closed) {
                inner.fail(ErrorKind::SessionEnded, e);
            }
        }
        inner.emit(HostEvent::Disconnected(who));
        return true;
    }
    false
}
