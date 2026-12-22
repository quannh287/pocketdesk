//! FFI surface for the Mac host engine (BoltFFI, ADR 0026). The SwiftUI app calls these; it never touches sockets or TLS.

use boltffi::{data, error, export};
use pocketdesk_host::{
    AdoError, ErrorKind, HostConfig, HostEngine, HostEvent as Event, JiraCall as HJiraCall,
    JiraChange as HJiraChange, JiraError, JiraLive as HJiraLive, JiraNote as HJiraNote,
    JiraOutcome as HJiraOutcome, JiraPhase as HJiraPhase, JiraRules as HJiraRules,
    JiraRun as HJiraRun, JiraRunKind as HJiraRunKind, JiraTicket as HJiraTicket, KeyStore,
};
use pocketdesk_protocol::AckError;
use pocketdesk_session::pair::hex;
use std::collections::HashMap;
use std::future::Future;
use std::sync::{Arc, LazyLock};

boltffi::scaffolding!();

/// BoltFFI has no executor: Swift polls the futures, so the engine's tokio tasks need a runtime of their own.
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

/// Codes, not sentences: the app words each one in its own catalog (ADR 0025).
#[error]
#[derive(Debug)]
pub enum HostFfiError {
    Ack { code: AckCode },
    Ado { kind: AdoErrorKind, detail: String },
    Jira { kind: JiraErrorKind, detail: String },
    Io { detail: String },
    BadInput { detail: String },
}

impl std::fmt::Display for HostFfiError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{self:?}")
    }
}

fn io(e: impl std::fmt::Display) -> HostFfiError {
    HostFfiError::Io {
        detail: e.to_string(),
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
pub enum AdoErrorKind {
    NotConfigured,
    Unauthorized,
    Network,
    Http,
    /// Push only: the item did not come back from ADO.
    Missing,
    /// Push only: the item is `Removed` on ADO.
    Removed,
    /// Push only: ADO's hours moved since the sheet opened.
    Changed,
}

impl AdoErrorKind {
    fn of(e: &AdoError) -> Self {
        match e {
            AdoError::NotConfigured => AdoErrorKind::NotConfigured,
            AdoError::Unauthorized => AdoErrorKind::Unauthorized,
            AdoError::Http(..) => AdoErrorKind::Http,
            AdoError::Network(_) => AdoErrorKind::Network,
        }
    }

    /// The `code` of a push result row; an unknown one reads as a network failure.
    fn from_code(code: &str) -> Self {
        match code {
            "notConfigured" => AdoErrorKind::NotConfigured,
            "unauthorized" => AdoErrorKind::Unauthorized,
            "http" => AdoErrorKind::Http,
            "missing" => AdoErrorKind::Missing,
            "removed" => AdoErrorKind::Removed,
            "changed" => AdoErrorKind::Changed,
            _ => AdoErrorKind::Network,
        }
    }
}

#[data]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum JiraErrorKind {
    NotConfigured,
    Unauthorized,
    Network,
    Http,
    /// The same four on the ADO side of an import, so an expired PAT is never worded as Jira's.
    AdoNotConfigured,
    AdoUnauthorized,
    AdoNetwork,
    AdoHttp,
    /// The configured area path is empty or not on ADO; the detail carries the path.
    AreaMissing,
    /// The backlog or this week's sprint path is not on ADO; the detail carries the path.
    IterationMissing,
    /// Apply only: the row no longer matches a fresh preview.
    Missing,
    /// Apply only: ADO's `rev` moved since the preview was built.
    Changed,
    /// Apply only: the tier gate refused the write (never a human-reachable case today).
    Denied,
    /// Apply only: another import is still running.
    Busy,
}

impl JiraErrorKind {
    fn of(e: &JiraError) -> Self {
        Self::from_code(e.code())
    }

    /// The `code` of a `jira_apply` result row, or of a whole-batch failure (`JiraError::code`);
    /// an unknown one reads as a network failure.
    fn from_code(code: &str) -> Self {
        match code {
            "notConfigured" => JiraErrorKind::NotConfigured,
            "unauthorized" => JiraErrorKind::Unauthorized,
            "http" => JiraErrorKind::Http,
            "adoNotConfigured" => JiraErrorKind::AdoNotConfigured,
            "adoUnauthorized" => JiraErrorKind::AdoUnauthorized,
            "adoNetwork" => JiraErrorKind::AdoNetwork,
            "adoHttp" => JiraErrorKind::AdoHttp,
            "areaMissing" => JiraErrorKind::AreaMissing,
            "iterationMissing" => JiraErrorKind::IterationMissing,
            "missing" => JiraErrorKind::Missing,
            "changed" => JiraErrorKind::Changed,
            "denied" => JiraErrorKind::Denied,
            "busy" => JiraErrorKind::Busy,
            _ => JiraErrorKind::Network,
        }
    }
}

#[data]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HostErrorKind {
    SaveFailed,
    UsbFailed,
    LanFailed,
    InviteExpired,
    PairRejected,
    PairFailed,
    PairRetrying,
    SessionEnded,
    AgentFailed,
    PanelFailed,
}

impl From<ErrorKind> for HostErrorKind {
    fn from(k: ErrorKind) -> Self {
        match k {
            ErrorKind::SaveFailed => HostErrorKind::SaveFailed,
            ErrorKind::UsbFailed => HostErrorKind::UsbFailed,
            ErrorKind::LanFailed => HostErrorKind::LanFailed,
            ErrorKind::InviteExpired => HostErrorKind::InviteExpired,
            ErrorKind::PairRejected => HostErrorKind::PairRejected,
            ErrorKind::PairFailed => HostErrorKind::PairFailed,
            ErrorKind::PairRetrying => HostErrorKind::PairRetrying,
            ErrorKind::SessionEnded => HostErrorKind::SessionEnded,
            ErrorKind::AgentFailed => HostErrorKind::AgentFailed,
            ErrorKind::PanelFailed => HostErrorKind::PanelFailed,
        }
    }
}

#[data]
pub struct DeviceRecord {
    pub id: String,
    pub name: String,
    /// Hex SHA-256 of the phone's certificate.
    pub fp: String,
}

#[data]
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
        /// What it touches, one per line: other people's text, shown as data.
        detail: Option<String>,
    },
    Connected {
        fp: String,
    },
    Disconnected {
        fp: String,
    },
    /// `detail` is technical English for logs; show text chosen from `kind`.
    Error {
        kind: HostErrorKind,
        detail: String,
    },
    StateChanged {
        module: String,
    },
    /// The host rotated its key; every device was unpaired.
    NewKey,
    /// A client asked the sound player to act; `args` is JSON (ADR 0029).
    SoundCommand {
        action: String,
        args: String,
    },
    /// An agent asked the app itself for something; answer with `answer_app` (ADR 0033).
    AppRequested {
        id: u64,
        action: String,
        args: String,
    },
}

#[data]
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
            detail,
        } => HostEvent::ApprovalRequested {
            id,
            device,
            module,
            action,
            detail,
        },
        Event::Connected(fp) => HostEvent::Connected { fp },
        Event::Disconnected(fp) => HostEvent::Disconnected { fp },
        Event::Error { kind, detail } => HostEvent::Error {
            kind: kind.into(),
            detail,
        },
        Event::StateChanged(module) => HostEvent::StateChanged { module },
        Event::NewKey => HostEvent::NewKey,
        Event::SoundCommand { action, args } => HostEvent::SoundCommand { action, args },
        Event::AppRequested { id, action, args } => HostEvent::AppRequested { id, action, args },
    }
}

/// Implemented by the app; called from a background thread.
#[export]
pub trait HostListener: Send + Sync {
    fn on_event(&self, event: HostEvent);
}

#[data]
pub struct HostSettings {
    pub dir: String,
    /// Keep the host's TLS key in the macOS Keychain instead of `identity.json`.
    pub use_keychain: bool,
    /// Phone listener port to reach through `adb forward`; 0 turns USB off.
    pub android_usb_port: u16,
    /// Our own folder inside iCloud Drive; read only once the person turns sharing on (ADR 0038).
    pub icloud_dir: String,
    /// This Mac's name, as the other Mac will show it.
    pub device_name: String,
}

#[data]
pub struct IcloudSide {
    pub device: String,
    /// Epoch ms; 0 when unknown.
    pub edited_at: i64,
    pub tasks: u32,
}

#[data]
pub enum IcloudStatus {
    Off,
    Unavailable,
    Synced {
        at: Option<i64>,
    },
    Waiting,
    Conflict {
        mine: IcloudSide,
        theirs: IcloudSide,
    },
    NeedsUpdate,
    Failed {
        detail: String,
    },
}

impl From<pocketdesk_host::IcloudSide> for IcloudSide {
    fn from(s: pocketdesk_host::IcloudSide) -> Self {
        IcloudSide {
            device: s.device,
            edited_at: s.edited_at,
            tasks: s.tasks as u32,
        }
    }
}

impl From<pocketdesk_host::IcloudStatus> for IcloudStatus {
    fn from(s: pocketdesk_host::IcloudStatus) -> Self {
        use pocketdesk_host::IcloudStatus as S;
        match s {
            S::Off => IcloudStatus::Off,
            S::Unavailable => IcloudStatus::Unavailable,
            S::Synced { at } => IcloudStatus::Synced { at },
            S::Waiting => IcloudStatus::Waiting,
            S::Conflict { mine, theirs } => IcloudStatus::Conflict {
                mine: mine.into(),
                theirs: theirs.into(),
            },
            S::NeedsUpdate => IcloudStatus::NeedsUpdate,
            S::Failed(detail) => IcloudStatus::Failed { detail },
        }
    }
}

#[data]
pub struct PanelRecord {
    pub id: String,
    pub name: String,
    pub created_at: i64,
    /// Epoch ms of the panel's last request since the app started; `None` = not seen yet.
    pub last_seen: Option<i64>,
}

/// The saved Azure DevOps connection as the UI sees it. There is no field for the token:
/// it goes in one way, through `set_ado_config`, and never comes back out.
#[data]
pub struct AdoConfig {
    pub host: String,
    pub org: String,
    pub project: String,
    /// `@CurrentIteration` resolves against a team; empty means the project's default team.
    pub team: String,
    pub has_pat: bool,
}

/// One line of the end-of-day sheet.
#[data]
pub struct AdoRow {
    pub id: u64,
    pub title: String,
    /// What Focus calls it, and what ADO called it when it was last read.
    pub state: String,
    pub remote_state: String,
    pub priority: u32,
    pub remote_priority: u32,
    /// Hours Focus measured; the truth, and the only one of the three it owns.
    pub measured: f64,
    pub remote_work: f64,
    /// What `measured` would leave in ADO, and what the sheet offers by default.
    pub target_work: f64,
    /// ADO's `rev` as of this row; a push opens with `test /rev` on this value.
    pub remote_rev: u64,
    /// The item did not come back in the last sync; it may have left the sprint.
    pub stale: bool,
}

/// One line as confirmed. The numbers may differ from what the sheet offered: the person
/// may under-report, and what they chose is what gets written.
#[data]
pub struct AdoPushRow {
    pub id: u64,
    pub target_work: f64,
    /// `None` leaves the state alone.
    pub target_state: Option<String>,
    /// `None` leaves the priority alone.
    pub target_priority: Option<u32>,
    /// `remote_rev` from the row this was built from; the patch is rejected whole if it moved.
    pub expect_rev: u64,
    /// Measured hours to settle locally once ADO takes it.
    pub commit_pushed_work: f64,
}

#[data]
pub struct AdoResult {
    pub id: u64,
    pub ok: bool,
    pub error: Option<AdoErrorKind>,
    /// Technical detail for the log; `None` when the row went through.
    pub detail: Option<String>,
}

/// The saved Jira connection as the UI sees it. There is no field for the token: it goes in one
/// way, through `set_jira_config`, and never comes back out.
#[data]
pub struct JiraConfig {
    pub site: String,
    pub email: String,
    pub has_token: bool,
    pub extra_jql: String,
    pub key_field: String,
    pub area_path: String,
    pub sprint_root: String,
    pub anchor_sprint: u32,
    /// `YYYY-MM-DD`.
    pub anchor_date: String,
    pub sync_comments: bool,
}

#[data]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum JiraAction {
    Create,
    Update,
    /// Finished on ADO: shown so the person knows Jira moved, never written.
    Held,
}

#[data]
pub struct JiraFieldDiff {
    /// A stable id (`title`, `state`, `targetDate`, ...) the app words; never shown raw.
    pub name: String,
    /// Empty on a `Create` row: there is nothing on ADO yet to show as "from".
    pub from: String,
    pub to: String,
}

/// One line of the "Nhập từ Jira" sheet. `key` is what `jira_apply` is handed back to confirm it.
#[data]
pub struct JiraPreviewRow {
    pub key: String,
    pub jira_key: String,
    pub title: String,
    /// The ADO work item type it is (or will be).
    pub kind: String,
    pub ado_id: Option<u64>,
    pub action: JiraAction,
    pub fields: Vec<JiraFieldDiff>,
    pub notes: Vec<JiraNote>,
}

/// A fact about a row that is not a field write; `code` is one of `jira_sync::Note`'s, worded
/// by the app with `args`.
#[data]
pub struct JiraNote {
    pub code: String,
    pub args: Vec<String>,
}

#[data]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum JiraPhase {
    Connecting,
    Comparing,
    Writing,
}

/// One issue as it goes by; while comparing, `outcome` is what would happen to it.
#[data]
pub struct JiraLiveLine {
    pub jira_key: String,
    pub title: String,
    pub outcome: JiraOutcome,
}

/// The run or preview in flight; `done`/`total` count issues within `phase`.
#[data]
pub struct JiraProgress {
    pub running: bool,
    /// `None` for a preview.
    pub kind: Option<JiraRunKind>,
    pub started_ms: i64,
    pub phase: JiraPhase,
    pub done: u32,
    pub total: u32,
    pub current: String,
    /// Issues that already match ADO; counted, not listed.
    pub matched: u32,
    pub lines: Vec<JiraLiveLine>,
}

#[data]
pub struct JiraResult {
    pub key: String,
    pub ok: bool,
    pub error: Option<JiraErrorKind>,
    /// Technical detail for the log; `None` when the row went through.
    pub detail: Option<String>,
}

/// One HTTP call a run made (or, for a dry run, would have made) — the Jira page's per-ticket
/// call log (ADR 0027).
#[data]
pub struct JiraCall {
    pub method: String,
    pub url: String,
    /// `None` for a dry run's synthetic, never-sent call.
    pub status: Option<u32>,
    pub request: Option<String>,
    pub response: Option<String>,
    pub retries: u32,
    pub duration_ms: u64,
    pub error: Option<String>,
}

#[data]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum JiraOutcome {
    Created,
    Updated,
    Skipped,
    Failed,
}

#[data]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum JiraRunKind {
    Sync,
    DryRun,
    Retry,
}

/// One ticket's result within a [`JiraRun`]: the field write plus every call it took.
#[data]
pub struct JiraTicket {
    pub key: String,
    pub jira_key: String,
    pub title: String,
    pub outcome: JiraOutcome,
    pub work_item_type: String,
    pub ado_id: Option<u64>,
    pub parent_key: Option<String>,
    pub error: Option<JiraErrorKind>,
    /// Technical detail behind `error`, for the call log.
    pub detail: Option<String>,
    pub changes: Vec<JiraFieldDiff>,
    pub notes: Vec<JiraNote>,
    pub calls: Vec<JiraCall>,
}

/// One "Nhập từ Jira" execution, kept so the person can look back at what a past run did
/// (ADR 0027).
#[data]
pub struct JiraRun {
    pub id: u64,
    pub started_ms: i64,
    pub duration_ms: u64,
    pub kind: JiraRunKind,
    pub dry_run: bool,
    pub cancelled: bool,
    /// Set when the run stopped before its first ticket (pre-flight, a rejected token, ...).
    pub error: Option<JiraErrorKind>,
    pub detail: Option<String>,
    /// Issues left out of `tickets` because ADO already matches; 0 in older runs.
    pub matched: u32,
    pub tickets: Vec<JiraTicket>,
}

/// `jira_apply`/`jira_retry_failed`'s return: the run it was saved as, plus one result per row.
#[data]
pub struct JiraApplyResult {
    pub run_id: u64,
    pub results: Vec<JiraResult>,
}

/// The real option lists for the Mappings screen's pickers (ADR 0027).
#[data]
pub struct JiraCatalog {
    pub jira_issue_types: Vec<String>,
    pub jira_statuses: Vec<String>,
    pub jira_priorities: Vec<String>,
    pub ado_work_item_types: Vec<String>,
    pub ado_states: HashMap<String, Vec<String>>,
}

/// Issue-type/status/priority name -> ADO value, editable from the Mappings screen (ADR 0027).
#[data]
pub struct JiraRules {
    pub types: HashMap<String, String>,
    pub task_states: HashMap<String, String>,
    pub states: HashMap<String, String>,
    pub priorities: HashMap<String, String>,
}

/// One revision of an ADO work item, tagged whether this host's own write ledger produced it
/// (ADR 0027, Item History).
#[data]
pub struct JiraRevision {
    pub rev: u64,
    pub changed_date: String,
    pub changed_by: String,
    pub source: String,
}

impl From<HJiraOutcome> for JiraOutcome {
    fn from(o: HJiraOutcome) -> Self {
        match o {
            HJiraOutcome::Created => JiraOutcome::Created,
            HJiraOutcome::Updated => JiraOutcome::Updated,
            HJiraOutcome::Skipped => JiraOutcome::Skipped,
            HJiraOutcome::Failed => JiraOutcome::Failed,
        }
    }
}

impl From<HJiraRunKind> for JiraRunKind {
    fn from(k: HJiraRunKind) -> Self {
        match k {
            HJiraRunKind::Sync => JiraRunKind::Sync,
            HJiraRunKind::DryRun => JiraRunKind::DryRun,
            HJiraRunKind::Retry => JiraRunKind::Retry,
        }
    }
}

impl From<HJiraCall> for JiraCall {
    fn from(c: HJiraCall) -> Self {
        JiraCall {
            method: c.method,
            url: c.url,
            status: c.status.map(u32::from),
            request: c.request,
            response: c.response,
            retries: c.retries,
            duration_ms: c.duration_ms,
            error: c.error,
        }
    }
}

impl From<HJiraTicket> for JiraTicket {
    fn from(t: HJiraTicket) -> Self {
        JiraTicket {
            key: t.key,
            jira_key: t.jira_key,
            title: t.title,
            outcome: t.outcome.into(),
            work_item_type: t.work_item_type,
            ado_id: t.ado_id,
            parent_key: t.parent_key,
            error: t.code.as_deref().map(JiraErrorKind::from_code),
            detail: t.error,
            changes: t.changes.into_iter().map(JiraFieldDiff::from).collect(),
            notes: t.notes.into_iter().map(JiraNote::from).collect(),
            calls: t.calls.into_iter().map(JiraCall::from).collect(),
        }
    }
}

impl From<HJiraLive> for JiraProgress {
    fn from(l: HJiraLive) -> Self {
        JiraProgress {
            running: l.running,
            kind: l.kind.map(JiraRunKind::from),
            started_ms: l.started_ms,
            phase: match l.phase {
                HJiraPhase::Connecting => JiraPhase::Connecting,
                HJiraPhase::Comparing => JiraPhase::Comparing,
                HJiraPhase::Writing => JiraPhase::Writing,
            },
            done: l.done,
            total: l.total,
            current: l.current,
            matched: l.matched,
            lines: l
                .lines
                .into_iter()
                .map(|x| JiraLiveLine {
                    jira_key: x.jira_key,
                    title: x.title,
                    outcome: x.outcome.into(),
                })
                .collect(),
        }
    }
}

impl From<HJiraRun> for JiraRun {
    fn from(r: HJiraRun) -> Self {
        JiraRun {
            id: r.id,
            started_ms: r.started_ms,
            duration_ms: r.duration_ms,
            kind: r.kind.into(),
            dry_run: r.dry_run,
            cancelled: r.cancelled,
            error: r.error_code.as_deref().map(JiraErrorKind::from_code),
            detail: r.error,
            matched: r.matched,
            tickets: r.tickets.into_iter().map(JiraTicket::from).collect(),
        }
    }
}

impl From<HJiraChange> for JiraFieldDiff {
    fn from(c: HJiraChange) -> Self {
        JiraFieldDiff {
            name: c.name,
            from: c.from,
            to: c.to,
        }
    }
}

impl From<HJiraNote> for JiraNote {
    fn from(n: HJiraNote) -> Self {
        JiraNote {
            code: n.code,
            args: n.args,
        }
    }
}

impl From<HJiraRules> for JiraRules {
    fn from(r: HJiraRules) -> Self {
        JiraRules {
            types: r.types,
            task_states: r.task_states,
            states: r.states,
            priorities: r.priorities,
        }
    }
}

impl From<JiraRules> for HJiraRules {
    fn from(r: JiraRules) -> Self {
        HJiraRules {
            types: r.types,
            task_states: r.task_states,
            states: r.states,
            priorities: r.priorities,
        }
    }
}

fn jira_results(out: Vec<serde_json::Value>) -> Vec<JiraResult> {
    out.iter()
        .map(|v| JiraResult {
            key: v["key"].as_str().unwrap_or_default().into(),
            ok: v["ok"].as_bool().unwrap_or_default(),
            error: v["code"].as_str().map(JiraErrorKind::from_code),
            detail: v["error"].as_str().map(str::to_string),
        })
        .collect()
}

#[data]
pub struct SnapshotRecord {
    pub rev: u64,
    pub state_json: String,
}

#[export]
pub struct PocketHost {
    engine: HostEngine,
}

#[export]
impl PocketHost {
    /// Pulls the current sprint in; the count is how many items came back.
    pub async fn ado_sync(&self) -> Result<u32, HostFfiError> {
        on_rt(self.engine.ado_sync())
            .await
            .map(|n| n as u32)
            .map_err(|e| HostFfiError::Ado {
                kind: AdoErrorKind::of(&e),
                detail: e.to_string(),
            })
    }

    /// The rows the end-of-day sheet should offer.
    pub async fn ado_pending(&self) -> Vec<AdoRow> {
        on_rt(self.engine.ado_pending())
            .await
            .iter()
            .map(|v| AdoRow {
                id: v["id"].as_u64().unwrap_or_default(),
                title: v["title"].as_str().unwrap_or_default().into(),
                state: v["state"].as_str().unwrap_or_default().into(),
                remote_state: v["remoteState"].as_str().unwrap_or_default().into(),
                priority: v["priority"].as_u64().unwrap_or_default() as u32,
                remote_priority: v["remotePriority"].as_u64().unwrap_or_default() as u32,
                measured: v["measured"].as_f64().unwrap_or_default(),
                remote_work: v["remoteWork"].as_f64().unwrap_or_default(),
                target_work: v["targetWork"].as_f64().unwrap_or_default(),
                remote_rev: v["remoteRev"].as_u64().unwrap_or_default(),
                stale: v["stale"].as_bool().unwrap_or_default(),
            })
            .collect()
    }

    /// Writes the confirmed rows, one at a time; one result per row, in the order given.
    pub async fn ado_push(&self, rows: Vec<AdoPushRow>) -> Vec<AdoResult> {
        let rows = rows
            .into_iter()
            .map(|r| pocketdesk_host::PushRow {
                id: r.id,
                target_work: r.target_work,
                target_state: r.target_state,
                target_priority: r.target_priority,
                expect_rev: r.expect_rev,
                commit_pushed_work: r.commit_pushed_work,
            })
            .collect();
        on_rt(self.engine.ado_push(rows))
            .await
            .iter()
            .map(|v| AdoResult {
                id: v["id"].as_u64().unwrap_or_default(),
                ok: v["ok"].as_bool().unwrap_or_default(),
                error: v["code"].as_str().map(AdoErrorKind::from_code),
                detail: v["error"].as_str().map(str::to_string),
            })
            .collect()
    }

    /// The rows the "Nhập từ Jira" sheet should offer.
    pub async fn jira_preview(&self) -> Result<Vec<JiraPreviewRow>, HostFfiError> {
        on_rt(self.engine.jira_preview())
            .await
            .map(|rows| {
                rows.iter()
                    .map(|v| JiraPreviewRow {
                        key: v["key"].as_str().unwrap_or_default().into(),
                        jira_key: v["jiraKey"].as_str().unwrap_or_default().into(),
                        title: v["title"].as_str().unwrap_or_default().into(),
                        kind: v["kind"].as_str().unwrap_or_default().into(),
                        ado_id: v["adoId"].as_u64(),
                        action: match v["action"].as_str() {
                            Some("create") => JiraAction::Create,
                            Some("held") => JiraAction::Held,
                            _ => JiraAction::Update,
                        },
                        fields: v["fields"]
                            .as_array()
                            .into_iter()
                            .flatten()
                            .map(|f| JiraFieldDiff {
                                name: f["name"].as_str().unwrap_or_default().into(),
                                from: f["from"].as_str().unwrap_or_default().into(),
                                to: f["to"].as_str().unwrap_or_default().into(),
                            })
                            .collect(),
                        notes: v["notes"]
                            .as_array()
                            .into_iter()
                            .flatten()
                            .map(|n| JiraNote {
                                code: n["code"].as_str().unwrap_or_default().into(),
                                args: strings(&n["args"]),
                            })
                            .collect(),
                    })
                    .collect()
            })
            .map_err(jira_err)
    }

    /// Proves the Jira token, the PAT and every path an import writes; the Jira account's name.
    pub async fn jira_check(&self) -> Result<String, HostFfiError> {
        on_rt(self.engine.jira_check()).await.map_err(jira_err)
    }

    pub fn jira_progress(&self) -> JiraProgress {
        self.engine.jira_progress().into()
    }

    /// The scan behind a `jira_preview` in flight.
    pub fn jira_preview_progress(&self) -> JiraProgress {
        self.engine.jira_preview_progress().into()
    }

    /// A dry run over everything `jira_preview` would offer, in one scan; the saved run's id.
    pub async fn jira_dry_run(&self) -> JiraApplyResult {
        let (run_id, out) = on_rt(self.engine.jira_dry_run()).await;
        JiraApplyResult {
            run_id,
            results: jira_results(out),
        }
    }

    /// Stops the running apply after the ticket in flight; it is saved as a cancelled run.
    pub fn jira_cancel(&self) {
        self.engine.jira_cancel();
    }

    /// Writes the confirmed rows, one at a time — or, with `dry_run`, builds the same report
    /// without sending anything — and keeps the result as a new run (ADR 0027).
    pub async fn jira_apply(&self, keys: Vec<String>, dry_run: bool) -> JiraApplyResult {
        let (run_id, out) = on_rt(self.engine.jira_apply(keys, dry_run)).await;
        JiraApplyResult {
            run_id,
            results: jira_results(out),
        }
    }

    /// Re-applies only the tickets an earlier run marked Failed, as its own new run.
    pub async fn jira_retry_failed(&self, run_id: u64) -> JiraApplyResult {
        let (run_id, out) = on_rt(self.engine.jira_retry_failed(run_id)).await;
        JiraApplyResult {
            run_id,
            results: jira_results(out),
        }
    }

    /// Every run kept for this connection, newest first — the Jira page's history list.
    pub fn jira_runs(&self) -> Vec<JiraRun> {
        self.engine
            .jira_runs()
            .into_iter()
            .map(JiraRun::from)
            .collect()
    }

    /// The real option lists for the Mappings screen's pickers.
    pub async fn jira_catalog(&self, refresh: bool) -> Result<JiraCatalog, HostFfiError> {
        on_rt(self.engine.jira_catalog(refresh))
            .await
            .map(|v| JiraCatalog {
                jira_issue_types: strings(&v["jiraIssueTypes"]),
                jira_statuses: strings(&v["jiraStatuses"]),
                jira_priorities: strings(&v["jiraPriorities"]),
                ado_work_item_types: strings(&v["adoWorkItemTypes"]),
                ado_states: v["adoStates"]
                    .as_object()
                    .into_iter()
                    .flatten()
                    .map(|(k, v)| (k.clone(), strings(v)))
                    .collect(),
            })
            .map_err(jira_err)
    }

    /// Every revision of an ADO work item, tagged whether this host's own writes produced it.
    pub async fn jira_item_history(&self, id: u64) -> Result<Vec<JiraRevision>, HostFfiError> {
        on_rt(self.engine.jira_item_history(id))
            .await
            .map(|rows| {
                rows.iter()
                    .map(|v| JiraRevision {
                        rev: v["rev"].as_u64().unwrap_or_default(),
                        changed_date: v["changedDate"].as_str().unwrap_or_default().into(),
                        changed_by: v["changedBy"].as_str().unwrap_or_default().into(),
                        source: v["source"].as_str().unwrap_or_default().into(),
                    })
                    .collect()
            })
            .map_err(jira_err)
    }

    /// The Mappings screen's current issue-type/status/priority -> ADO mapping.
    pub fn jira_rules(&self) -> JiraRules {
        self.engine.jira_rules().into()
    }

    /// The compiled-in mapping, for "back to defaults".
    pub fn jira_default_rules(&self) -> JiraRules {
        self.engine.jira_default_rules().into()
    }

    /// Overwrites the mapping outright; the screen always saves the full merged set.
    pub fn set_jira_rules(&self, rules: JiraRules) -> Result<(), HostFfiError> {
        self.engine
            .set_jira_rules(&HJiraRules::from(rules))
            .map_err(io)
    }
}

fn jira_err(e: JiraError) -> HostFfiError {
    HostFfiError::Jira {
        kind: JiraErrorKind::of(&e),
        detail: e.detail(),
    }
}

fn strings(v: &serde_json::Value) -> Vec<String> {
    v.as_array()
        .into_iter()
        .flatten()
        .filter_map(|s| s.as_str().map(str::to_string))
        .collect()
}

#[export]
pub async fn start_host(
    settings: HostSettings,
    listener: Arc<dyn HostListener>,
) -> Result<PocketHost, HostFfiError> {
    on_rt(start(settings, listener)).await
}

async fn start(
    settings: HostSettings,
    listener: Arc<dyn HostListener>,
) -> Result<PocketHost, HostFfiError> {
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
        icloud: Some(pocketdesk_host::IcloudConfig {
            dir: settings.icloud_dir.into(),
            device: settings.device_name,
        }),
    };
    let (engine, mut events) = HostEngine::start(cfg).await.map_err(io)?;
    tokio::spawn(async move {
        while let Some(e) = events.recv().await {
            listener.on_event(to_ffi(e));
        }
    });
    Ok(PocketHost { engine })
}

#[export]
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
        on_rt(self.engine.forget_device(&fp)).await;
        Ok(())
    }

    /// New key: a fresh host identity, every phone unpaired and asked to scan a new QR.
    pub async fn new_key(&self) -> Result<(), HostFfiError> {
        on_rt(self.engine.new_key()).await.map_err(io)
    }

    /// Answers a `PairRequested` or `ApprovalRequested` event.
    pub fn resolve(&self, id: u64, answer: bool) {
        self.engine.resolve(id, answer);
    }

    /// Answers an `AppRequested` event with JSON: `{"ok": …}` or `{"error": "…"}`.
    pub fn answer_app(&self, id: u64, reply_json: String) {
        let bad = || serde_json::json!({ "error": "badReply" });
        self.engine.answer_app(
            id,
            serde_json::from_str(&reply_json).unwrap_or_else(|_| bad()),
        );
    }

    pub async fn snapshot(&self, module: String) -> Option<SnapshotRecord> {
        on_rt(self.engine.snapshot(&module))
            .await
            .map(|(rev, v)| SnapshotRecord {
                rev,
                state_json: v.to_string(),
            })
    }

    /// Focus statistics as JSON; `tz_ms` is the viewer's UTC offset, which the core has no way to know.
    pub async fn focus_stats(&self, tz_ms: i64) -> String {
        on_rt(
            self.engine
                .query("focus", "stats", serde_json::json!({ "tzMs": tz_ms })),
        )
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
        on_rt(self.engine.add_panel(&name, serial))
            .await
            .map_err(io)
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
        on_rt(self.engine.forget_panel(&id)).await.map_err(io)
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

    pub fn ado_config(&self) -> AdoConfig {
        let s = self.engine.ado_settings();
        AdoConfig {
            host: s.host,
            org: s.org,
            project: s.project,
            team: s.team,
            has_pat: s.has_pat,
        }
    }

    /// An empty `pat` keeps the stored one, so editing the project does not make the person
    /// retype the token.
    pub fn set_ado_config(&self, config: AdoConfig, pat: String) -> Result<(), HostFfiError> {
        self.engine
            .set_ado_config(
                &pocketdesk_host::AdoSettings {
                    host: config.host,
                    org: config.org,
                    project: config.project,
                    team: config.team,
                    has_pat: false,
                },
                &pat,
            )
            .map_err(io)
    }

    pub fn icloud_enabled(&self) -> bool {
        self.engine.icloud_enabled()
    }

    pub fn icloud_status(&self) -> IcloudStatus {
        self.engine.icloud_status().into()
    }

    pub async fn set_icloud(&self, on: bool) -> Result<(), HostFfiError> {
        on_rt(self.engine.set_icloud(on)).await.map_err(io)
    }

    /// Ends a conflict by keeping one copy; the other goes to `backups/` in the data folder.
    pub async fn resolve_icloud(&self, keep_mine: bool) {
        on_rt(self.engine.resolve_icloud(if keep_mine {
            pocketdesk_host::IcloudKeep::Mine
        } else {
            pocketdesk_host::IcloudKeep::Theirs
        }))
        .await
    }

    pub fn clear_ado_config(&self) {
        self.engine.clear_ado_config();
    }

    pub fn jira_config(&self) -> JiraConfig {
        let s = self.engine.jira_settings();
        JiraConfig {
            site: s.site,
            email: s.email,
            has_token: s.has_token,
            extra_jql: s.extra_jql,
            key_field: s.key_field,
            area_path: s.area_path,
            sprint_root: s.sprint_root,
            anchor_sprint: s.anchor_sprint,
            anchor_date: s.anchor_date,
            sync_comments: s.sync_comments,
        }
    }

    /// An empty `token` keeps the stored one, so editing a field does not make the person
    /// retype it.
    pub fn set_jira_config(&self, config: JiraConfig, token: String) -> Result<(), HostFfiError> {
        self.engine
            .set_jira_config(
                &pocketdesk_host::JiraSettings {
                    site: config.site,
                    email: config.email,
                    extra_jql: config.extra_jql,
                    key_field: config.key_field,
                    area_path: config.area_path,
                    sprint_root: config.sprint_root,
                    anchor_sprint: config.anchor_sprint,
                    anchor_date: config.anchor_date,
                    sync_comments: config.sync_comments,
                    has_token: false,
                },
                &token,
            )
            .map_err(io)
    }

    pub fn clear_jira_config(&self) {
        self.engine.clear_jira_config();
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

    pub async fn local_command(
        &self,
        module: String,
        action: String,
        args_json: String,
    ) -> Result<(), HostFfiError> {
        let args = serde_json::from_str(&args_json).map_err(|e| HostFfiError::BadInput {
            detail: e.to_string(),
        })?;
        on_rt(self.engine.local_command(&module, &action, args))
            .await
            .map_err(|e| HostFfiError::Ack { code: e.into() })
    }
}

fn parse_fp(s: &str) -> Result<pocketdesk_session::tls::Fp, HostFfiError> {
    let bytes: Vec<u8> = (0..s.len() / 2)
        .map_while(|i| {
            s.get(i * 2..i * 2 + 2)
                .and_then(|h| u8::from_str_radix(h, 16).ok())
        })
        .collect();
    bytes.try_into().map_err(|_| HostFfiError::BadInput {
        detail: "fingerprint must be 64 hex characters".into(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::task::{Context, Poll, Wake};

    struct Unpark(std::thread::Thread);
    impl Wake for Unpark {
        fn wake(self: Arc<Self>) {
            self.0.unpark();
        }
    }

    /// Polls like Swift and Kotlin do: from a thread with no tokio runtime.
    fn foreign_block_on<F: Future>(f: F) -> F::Output {
        let mut f = std::pin::pin!(f);
        let waker = Arc::new(Unpark(std::thread::current())).into();
        loop {
            if let Poll::Ready(v) = f.as_mut().poll(&mut Context::from_waker(&waker)) {
                return v;
            }
            std::thread::park();
        }
    }

    #[test]
    fn exports_reach_a_multi_thread_runtime_without_one_of_their_own() {
        let flavor = foreign_block_on(on_rt(async {
            tokio::time::sleep(std::time::Duration::from_millis(5)).await;
            tokio::spawn(async { tokio::runtime::Handle::current().runtime_flavor() })
                .await
                .unwrap()
        }));
        assert_eq!(flavor, tokio::runtime::RuntimeFlavor::MultiThread);
    }
}
