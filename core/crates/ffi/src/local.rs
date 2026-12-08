//! The phone's own Focus list (ADR 0009): the same `App` + `FocusModule` the host runs, saved in the app's data dir.

use crate::{ack_name, ClientEvent, ClientListener, MirrorRecord};
use pocketdesk_app::{App, ApprovalRequest, Approver, BoxFuture, FileAudit, Principal};
use pocketdesk_focus::FocusModule;
use serde_json::Value;
use std::collections::{BTreeSet, HashMap};
use std::path::PathBuf;
use std::sync::{Arc, Condvar, Mutex};
use tokio::runtime::Runtime;
use tokio::sync::mpsc::UnboundedReceiver;

fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}

/// Only `LocalUser` dispatches here, and it never needs approval.
struct NoApprover;
impl Approver for NoApprover {
    fn approve<'a>(&'a self, _: &'a ApprovalRequest) -> BoxFuture<'a, bool> {
        Box::pin(async { false })
    }
}

struct Local {
    app: App,
    changed: UnboundedReceiver<String>,
    rt: Runtime,
    dir: PathBuf,
    saved: HashMap<String, u64>,
    listener: Arc<dyn ClientListener>,
    stopped: bool,
}

/// The ticker waits on `wake`; commands and drop notify it so it recomputes its deadline.
struct Shared {
    local: Mutex<Local>,
    wake: Condvar,
}

impl Local {
    /// Saves every module that changed since the last call and returns the events to send.
    /// The caller sends them after unlocking: listeners read `snapshot` back, which locks again.
    fn settle(&mut self) -> Vec<ClientEvent> {
        let mut out = vec![];
        let mut names = BTreeSet::new();
        while let Ok(n) = self.changed.try_recv() {
            names.insert(n);
        }
        for (name, rev, value) in self.app.persisted() {
            if self.saved.get(&name) == Some(&rev) {
                continue;
            }
            let path = self.dir.join(format!("{name}.json"));
            let tmp = path.with_extension("tmp");
            match std::fs::write(&tmp, value.to_string()).and_then(|_| std::fs::rename(&tmp, &path))
            {
                Ok(()) => {
                    self.saved.insert(name, rev);
                }
                Err(e) => out.push(ClientEvent::Error {
                    message: format!("Không lưu được {name}: {e}"),
                }),
            }
        }
        out.extend(
            names
                .into_iter()
                .map(|module| ClientEvent::Snapshot { module }),
        );
        out
    }
}

#[derive(uniffi::Object)]
pub struct LocalEngine {
    inner: Arc<Shared>,
}

impl Drop for LocalEngine {
    fn drop(&mut self) {
        self.inner.local.lock().unwrap().stopped = true;
        self.inner.wake.notify_one();
    }
}

#[uniffi::export]
pub fn start_local(
    dir: String,
    listener: Arc<dyn ClientListener>,
) -> Result<Arc<LocalEngine>, crate::FfiError> {
    let dir = PathBuf::from(dir);
    std::fs::create_dir_all(&dir).map_err(crate::fail)?;
    // Nobody else drives this engine, so the log is a usage log, not a security one.
    let audit = Arc::new(FileAudit::open(&dir.join("audit.jsonl")).map_err(crate::fail)?);
    let (mut app, changed) = App::new(Box::new(NoApprover), audit);
    let mut focus = FocusModule::new(Arc::new(now_ms));
    if let Some(saved) = std::fs::read(dir.join("focus.json"))
        .ok()
        .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
    {
        focus.restore(&saved);
    }
    app.register(Box::new(focus));
    let rt = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .map_err(crate::fail)?;
    let mut local = Local {
        app,
        changed,
        rt,
        dir,
        saved: HashMap::new(),
        listener,
        stopped: false,
    };
    // What was just loaded is already on disk.
    local.saved = local
        .app
        .persisted()
        .into_iter()
        .map(|(n, rev, _)| (n, rev))
        .collect();
    let inner = Arc::new(Shared {
        local: Mutex::new(local),
        wake: Condvar::new(),
    });
    spawn_ticker(inner.clone());
    Ok(Arc::new(LocalEngine { inner }))
}

/// Runs this thread on an efficiency core: it only ticks timers and writes files.
#[cfg(target_vendor = "apple")]
fn utility_qos() {
    // Safety: sets the QoS of the calling thread; no arguments to get wrong.
    unsafe { libc::pthread_set_qos_class_self_np(libc::qos_class_t::QOS_CLASS_UTILITY, 0) };
}

#[cfg(not(target_vendor = "apple"))]
fn utility_qos() {}

/// Sleeps until the next timer deadline (or a command), never on a fixed beat; stops when the engine is dropped.
fn spawn_ticker(sh: Arc<Shared>) {
    std::thread::spawn(move || {
        utility_qos();
        let mut l = sh.local.lock().unwrap();
        while !l.stopped {
            l.app.tick(now_ms());
            let (events, listener) = (l.settle(), l.listener.clone());
            drop(l);
            // Listeners read `snapshot` back, which locks again.
            events.into_iter().for_each(|e| listener.on_event(e));
            l = sh.local.lock().unwrap();
            if l.stopped {
                break;
            }
            l = match l.app.next_wake(now_ms()) {
                Some(d) => sh.wake.wait_timeout(l, d).unwrap().0,
                None => sh.wake.wait(l).unwrap(),
            };
        }
    });
}

#[uniffi::export]
impl LocalEngine {
    /// Runs a command at once; returns the ack error name (`badArgs`, `conflict`, ...) or nothing on success.
    pub fn send(&self, module: String, action: String, args_json: String) -> Option<String> {
        let Ok(args) = serde_json::from_str::<Value>(&args_json) else {
            return Some("badArgs".into());
        };
        let (res, events, listener) = {
            let mut l = self.inner.local.lock().unwrap();
            let Local { app, rt, .. } = &mut *l;
            let res = rt.block_on(app.dispatch(&Principal::LocalUser, &module, &action, &args));
            (res, l.settle(), l.listener.clone())
        };
        self.inner.wake.notify_one();
        events.into_iter().for_each(|e| listener.on_event(e));
        res.err().map(ack_name)
    }

    /// Focus runs this phone has not pushed to a host yet, as a JSON array; empty when there is nothing to send.
    pub fn unsent_history(&self) -> String {
        self.inner
            .local
            .lock()
            .unwrap()
            .app
            .query("focus", "unsentHistory", &Value::Null)
            .unwrap_or(Value::Null)
            .to_string()
    }

    pub fn snapshot(&self, module: String) -> Option<MirrorRecord> {
        let l = self.inner.local.lock().unwrap();
        l.app.snapshot(&module).map(|(rev, state)| MirrorRecord {
            rev,
            host_now: now_ms(),
            state_json: state.to_string(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Mutex as StdMutex, Weak};

    /// Reads the snapshot back inside the callback, like the Android app.
    struct Events(StdMutex<Vec<String>>, StdMutex<Option<Weak<LocalEngine>>>);
    impl ClientListener for Events {
        fn on_event(&self, e: ClientEvent) {
            if let ClientEvent::Snapshot { module } = e {
                if let Some(engine) = self.1.lock().unwrap().as_ref().and_then(Weak::upgrade) {
                    assert!(engine.snapshot(module.clone()).is_some());
                }
                self.0.lock().unwrap().push(module);
            }
        }
    }

    fn tasks(e: &LocalEngine) -> Vec<Value> {
        let s: Value =
            serde_json::from_str(&e.snapshot("focus".into()).unwrap().state_json).unwrap();
        s["tasks"].as_array().unwrap().clone()
    }

    #[test]
    fn the_phone_logs_what_it_runs_and_keeps_history_for_the_mac() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().to_str().unwrap().to_string();
        let events = Arc::new(Events(StdMutex::new(vec![]), StdMutex::new(None)));
        let e = start_local(path.clone(), events.clone()).unwrap();
        assert_eq!(e.unsent_history(), "[]", "nothing to push before any focus");

        e.send("focus".into(), "addTask".into(), r#"{"title":"a"}"#.into());
        e.send(
            "focus".into(),
            "toggleSelected".into(),
            r#"{"taskId":1}"#.into(),
        );
        e.send("focus".into(), "startFocus".into(), "{}".into());
        std::thread::sleep(std::time::Duration::from_millis(20));
        e.send("focus".into(), "stopFocus".into(), "{}".into());

        let log = std::fs::read_to_string(dir.path().join("audit.jsonl")).unwrap();
        assert_eq!(log.lines().count(), 4, "one line per command: {log}");
        assert!(log.contains(r#""action":"startFocus""#));

        let runs: Vec<Value> = serde_json::from_str(&e.unsent_history()).unwrap();
        assert_eq!(runs.len(), 1, "one round, one record");
        let to = runs[0]["to"].as_i64().unwrap();
        e.send(
            "focus".into(),
            "markExported".into(),
            format!("{{\"to\":{to}}}"),
        );
        assert_eq!(
            e.unsent_history(),
            "[]",
            "the watermark holds across a reconnect"
        );
    }

    #[test]
    fn works_without_a_host_and_survives_a_restart() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().to_str().unwrap().to_string();
        let events = Arc::new(Events(StdMutex::new(vec![]), StdMutex::new(None)));
        let e = start_local(path.clone(), events.clone()).unwrap();
        *events.1.lock().unwrap() = Some(Arc::downgrade(&e));
        assert_eq!(
            e.send(
                "focus".into(),
                "addTask".into(),
                r#"{"title":"viết ADR"}"#.into()
            ),
            None
        );
        assert_eq!(
            e.send(
                "focus".into(),
                "editTask".into(),
                r#"{"taskId":1,"title":"x","rev":5}"#.into()
            ),
            Some("conflict".into())
        );
        assert_eq!(
            e.send("focus".into(), "nope".into(), "{}".into()),
            Some("unknown".into())
        );
        assert_eq!(
            e.send("focus".into(), "addTask".into(), "not json".into()),
            Some("badArgs".into())
        );
        assert_eq!(
            events.0.lock().unwrap().as_slice(),
            ["focus"],
            "only the successful command is announced"
        );
        drop(e);

        let again = start_local(path, events).unwrap();
        assert_eq!(tasks(&again)[0]["title"], "viết ADR");
    }
}
