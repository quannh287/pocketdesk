//! Hands `focus.json` from one Mac to the next through a file in iCloud Drive (ADR 0038).
//!
//! The file carries a version vector, one counter per Mac: iCloud may silently drop one of two
//! simultaneous writes, and only the vector shows that the survivor never saw the other.

use crate::{ado_sync, now_ms, store, HostEvent, Inner};
use pocketdesk_app::Principal;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime};
use tokio::sync::{Mutex as AsyncMutex, Notify};
use tokio::time::{sleep, timeout};

/// Raise it whenever `focus.json` gains a field: an older app would drop that field on its next write.
const FORMAT: u32 = 1;
const POLL: Duration = Duration::from_secs(20);
/// Lets a burst of edits settle into one upload.
const SETTLE: Duration = Duration::from_secs(3);
/// Reading a file iCloud has evicted blocks until it downloads.
const PATIENCE: Duration = Duration::from_secs(5);

#[derive(Clone, Debug)]
pub struct IcloudConfig {
    /// Folder of our own inside iCloud Drive; its parent existing is what "iCloud is on" means.
    pub dir: PathBuf,
    /// This Mac's name, shown on the other one.
    pub device: String,
}

/// One side of a conflict, as much as a person needs to choose.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Side {
    pub device: String,
    pub edited_at: i64,
    pub tasks: usize,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub enum IcloudStatus {
    #[default]
    Off,
    /// iCloud Drive is not turned on for this Mac.
    Unavailable,
    /// `at` is when the shared copy was written, `None` before the first one.
    Synced {
        at: Option<i64>,
    },
    /// A newer copy is there; it is taken once the focus session ends.
    Waiting,
    Conflict {
        mine: Side,
        theirs: Side,
    },
    /// The shared copy was written by a newer app.
    NeedsUpdate,
    Failed(String),
}

type Versions = BTreeMap<String, u64>;

#[derive(Clone, Default, Serialize, Deserialize)]
#[serde(default)]
struct Stored {
    on: bool,
    /// The version this Mac's data descends from.
    seen: Versions,
    /// `edits` of the focus module when it last matched `seen`; `None` before the first match.
    edits: Option<u64>,
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Envelope {
    format: u32,
    versions: Versions,
    /// The writer's own edit counter, so it can recognise its write after a crash.
    edits: u64,
    saved_at: i64,
    device: String,
    focus: Value,
}

/// What iCloud's copy turned out to be.
enum Remote {
    NoDrive,
    Missing,
    Newer,
    Copy(Box<Envelope>),
}

#[derive(Default)]
pub(crate) struct Icloud {
    cfg: Option<IcloudConfig>,
    status: Mutex<IcloudStatus>,
    /// Held for a whole pass, so two never interleave; carries what the last one showed and read.
    pass: AsyncMutex<Pass>,
    wake: Notify,
}

#[derive(Default)]
struct Pass {
    stamp: Option<SystemTime>,
    /// The version of the shared copy a person was last asked about.
    asked: Option<Versions>,
}

impl Icloud {
    pub fn new(cfg: Option<IcloudConfig>) -> Self {
        Icloud {
            cfg,
            ..Default::default()
        }
    }
}

fn state_path(dir: &Path) -> PathBuf {
    dir.join("icloud.json")
}

fn load(dir: &Path) -> Stored {
    store::read_json(&state_path(dir))
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default()
}

fn save(dir: &Path, s: &Stored) -> io::Result<()> {
    store::write_atomic(&state_path(dir), &serde_json::to_vec(s)?)
}

fn covers(a: &Versions, b: &Versions) -> bool {
    b.iter().all(|(k, n)| a.get(k).copied().unwrap_or(0) >= *n)
}

fn union(a: &Versions, b: &Versions) -> Versions {
    let mut out = a.clone();
    for (k, n) in b {
        let e = out.entry(k.clone()).or_default();
        *e = (*e).max(*n);
    }
    out
}

fn bump(v: &Versions, me: &str) -> Versions {
    let mut out = v.clone();
    *out.entry(me.to_string()).or_default() += 1;
    out
}

/// The save without its bookkeeping, for telling whether two copies say the same thing.
fn content(v: &Value) -> Value {
    let mut v = v.clone();
    if let Some(o) = v.as_object_mut() {
        o.remove("edits");
        o.remove("editedAt");
    }
    v
}

fn side(device: &str, focus: &Value) -> Side {
    Side {
        device: device.to_string(),
        edited_at: focus["editedAt"].as_i64().unwrap_or(0),
        tasks: focus["tasks"].as_array().map_or(0, Vec::len),
    }
}

fn file(cfg: &IcloudConfig) -> PathBuf {
    cfg.dir.join("focus.json")
}

fn stamp(path: &Path) -> Option<SystemTime> {
    std::fs::metadata(path).ok()?.modified().ok()
}

fn read(cfg: &IcloudConfig) -> io::Result<Remote> {
    if !cfg.dir.parent().is_some_and(Path::is_dir) {
        return Ok(Remote::NoDrive);
    }
    let raw = match std::fs::read(file(cfg)) {
        Ok(raw) => raw,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Remote::Missing),
        Err(e) => return Err(e),
    };
    // The format is read on its own first: a newer one may not parse as today's envelope.
    let v: Value = serde_json::from_slice(&raw)?;
    if v["format"].as_u64().is_some_and(|f| f > u64::from(FORMAT)) {
        return Ok(Remote::Newer);
    }
    Ok(Remote::Copy(Box::new(serde_json::from_value(v)?)))
}

/// Keeps the copy a person did not pick; the name says which side it was.
fn backup(dir: &Path, which: &str, focus: &Value) -> io::Result<()> {
    let dir = dir.join("backups");
    std::fs::create_dir_all(&dir)?;
    store::write_atomic(
        &dir.join(format!("focus-{}-{which}.json", now_ms())),
        focus.to_string().as_bytes(),
    )
}

async fn blocking<T: Send + 'static>(
    f: impl FnOnce() -> io::Result<T> + Send + 'static,
) -> io::Result<T> {
    tokio::task::spawn_blocking(f)
        .await
        .map_err(io::Error::other)?
}

/// Which copy a person chose to keep.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Keep {
    Mine,
    Theirs,
}

/// One pass: read the shared copy, then take it, replace it, or report why neither is safe.
async fn pass(
    inner: &Arc<Inner>,
    cfg: &IcloudConfig,
    p: &mut Pass,
    keep: Option<Keep>,
) -> io::Result<IcloudStatus> {
    let mut st = load(&inner.dir);
    let me = inner.host_id.as_str();
    let c = cfg.clone();
    let (at, remote) = blocking(move || Ok((stamp(&file(&c)), read(&c)?))).await?;
    let remote = match remote {
        Remote::NoDrive => return Ok(IcloudStatus::Unavailable),
        Remote::Newer => return Ok(IcloudStatus::NeedsUpdate),
        Remote::Missing => None,
        Remote::Copy(e) => Some(*e),
    };

    // Held from the check to the change, so an edit made meanwhile cannot be written over.
    let mut app = inner.app.lock().await;
    let q = app.query("focus", "edits", &Value::Null);
    let (Some(q), Some(mine)) = (q, saved(&app)) else {
        return Err(io::Error::other("focus module is missing"));
    };
    let edits = q["edits"].as_u64().unwrap_or(0);
    if let Some(r) = &remote {
        // Written by this Mac just before it stopped, so `icloud.json` never heard of it.
        if r.versions == bump(&st.seen, me) {
            st.seen = r.versions.clone();
            st.edits = Some(r.edits);
        }
    }
    let dirty = match st.edits {
        None => q["empty"] != json!(true),
        Some(e) => e != edits,
    };

    let base = match &remote {
        None if !dirty && st.edits.is_none() => return Ok(IcloudStatus::Synced { at: None }),
        None => st.seen.clone(),
        Some(r) if covers(&st.seen, &r.versions) => {
            if !dirty && covers(&r.versions, &st.seen) {
                save(&inner.dir, &st)?;
                p.stamp = at;
                return Ok(IcloudStatus::Synced {
                    at: Some(r.saved_at),
                });
            }
            st.seen.clone()
        }
        Some(r) => {
            let newer = covers(&r.versions, &st.seen) && !dirty;
            let all = union(&st.seen, &r.versions);
            let chosen = keep.filter(|_| p.asked.as_ref() == Some(&r.versions));
            if newer || chosen == Some(Keep::Theirs) {
                if q["busy"] == json!(true) {
                    return Ok(if newer {
                        IcloudStatus::Waiting
                    } else {
                        IcloudStatus::Conflict {
                            mine: side(&cfg.device, &mine),
                            theirs: side(&r.device, &r.focus),
                        }
                    });
                }
                if !newer {
                    backup(&inner.dir, "mac", &mine)?;
                }
                app.dispatch(&Principal::LocalUser, "focus", "adoptState", &r.focus)
                    .await
                    .map_err(|e| io::Error::other(format!("shared copy refused: {e:?}")))?;
                // On disk before `icloud.json` claims it: the other order would let a crash
                // bring the old tasks back as if they were edits to the new ones.
                if let Some(v) = saved(&app) {
                    inner.save_module("focus", &v)?;
                }
                drop(app);
                st.seen = all;
                st.edits = Some(edits);
                save(&inner.dir, &st)?;
                // What ADO said since that copy was written is worth asking again.
                ado_sync::spawn(inner);
                return Ok(IcloudStatus::Synced {
                    at: Some(r.saved_at),
                });
            }
            if chosen == Some(Keep::Mine) {
                backup(&inner.dir, "icloud", &r.focus)?;
            } else if content(&r.focus) != content(&mine) {
                p.asked = Some(r.versions.clone());
                return Ok(IcloudStatus::Conflict {
                    mine: side(&cfg.device, &mine),
                    theirs: side(&r.device, &r.focus),
                });
            }
            all
        }
    };
    drop(app);

    let e = Envelope {
        format: FORMAT,
        versions: bump(&base, me),
        edits,
        saved_at: now_ms(),
        device: cfg.device.clone(),
        focus: mine,
    };
    inner.save_module("focus", &e.focus)?;
    let (c, bytes) = (cfg.clone(), serde_json::to_vec(&e)?);
    p.stamp = blocking(move || {
        // One level only: iCloud Drive itself is never ours to create.
        if !c.dir.is_dir() {
            std::fs::create_dir(&c.dir)?;
        }
        store::write_atomic(&file(&c), &bytes)?;
        Ok(stamp(&file(&c)))
    })
    .await?;
    st.seen = e.versions;
    st.edits = Some(edits);
    save(&inner.dir, &st)?;
    Ok(IcloudStatus::Synced {
        at: Some(e.saved_at),
    })
}

fn saved(app: &pocketdesk_app::App) -> Option<Value> {
    app.persisted()
        .into_iter()
        .find(|(n, ..)| n == "focus")
        .map(|(.., v)| v)
}

/// Whether a pass could find nothing to do; spares reading the whole file every `POLL`.
async fn idle(inner: &Arc<Inner>, cfg: &IcloudConfig, p: &Pass) -> bool {
    let synced = matches!(status(inner), IcloudStatus::Synced { .. });
    if !synced || p.stamp.is_none() || p.stamp != stamp(&file(cfg)) {
        return false;
    }
    let q = inner
        .app
        .lock()
        .await
        .query("focus", "edits", &Value::Null)
        .unwrap_or_default();
    load(&inner.dir).edits == q["edits"].as_u64()
}

async fn sync(inner: &Arc<Inner>, keep: Option<Keep>) {
    let Some(cfg) = inner.icloud.cfg.clone() else {
        return;
    };
    let mut p = inner.icloud.pass.lock().await;
    let next = if !load(&inner.dir).on {
        IcloudStatus::Off
    } else if keep.is_none() && idle(inner, &cfg, &p).await {
        return;
    } else {
        pass(inner, &cfg, &mut p, keep)
            .await
            .unwrap_or_else(|e| IcloudStatus::Failed(e.to_string()))
    };
    let changed = {
        let mut s = inner.icloud.status.lock().unwrap();
        std::mem::replace(&mut *s, next.clone()) != next
    };
    if changed {
        inner.emit(HostEvent::StateChanged("icloud".into()));
    }
}

pub fn status(inner: &Inner) -> IcloudStatus {
    inner.icloud.status.lock().unwrap().clone()
}

pub fn enabled(inner: &Inner) -> bool {
    inner.icloud.cfg.is_some() && load(&inner.dir).on
}

/// Turning it off keeps what was seen, so turning it on again does not ask about old news.
pub async fn set_enabled(inner: &Arc<Inner>, on: bool) -> io::Result<()> {
    {
        let _p = inner.icloud.pass.lock().await;
        let mut st = load(&inner.dir);
        st.on = on;
        save(&inner.dir, &st)?;
    }
    inner.audit_local("icloud", if on { "icloudOn" } else { "icloudOff" });
    sync(inner, None).await;
    inner.icloud.wake.notify_one();
    Ok(())
}

/// Ends a conflict. If the shared copy moved since the person was asked, it asks again instead.
pub async fn resolve(inner: &Arc<Inner>, keep: Keep) {
    inner.audit_local(
        "icloud",
        match keep {
            Keep::Mine => "keepMac",
            Keep::Theirs => "keepIcloud",
        },
    );
    sync(inner, Some(keep)).await;
}

/// Catches up before something leaves for ADO: hours the other Mac already wrote must not go twice.
pub async fn catch_up(inner: &Arc<Inner>) {
    let i = inner.clone();
    // Spawned, so giving up on a slow download does not cut a pass in half.
    let _ = timeout(PATIENCE, tokio::spawn(async move { sync(&i, None).await })).await;
}

pub async fn watch(inner: Arc<Inner>) {
    let mut rev = inner.state_rev.subscribe();
    loop {
        if !enabled(&inner) {
            inner.icloud.wake.notified().await;
            continue;
        }
        sync(&inner, None).await;
        // ponytail: polling a modification time; FSEvents if 20 s ever feels slow.
        tokio::select! {
            _ = sleep(POLL) => {}
            _ = inner.icloud.wake.notified() => {}
            r = rev.changed() => {
                if r.is_err() {
                    return;
                }
                sleep(SETTLE).await;
                rev.mark_unchanged();
            }
        }
    }
}
