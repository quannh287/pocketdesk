//! The phone's own Focus list (ADR 0009): the same `App` + `FocusModule` the host runs, saved in the app's data dir.

use crate::{ack_name, ClientEvent, ClientListener, MirrorRecord};
use pocketdesk_app::{App, ApprovalRequest, Approver, AuditEntry, AuditSink, BoxFuture, Principal};
use pocketdesk_focus::FocusModule;
use serde_json::Value;
use std::collections::{BTreeSet, HashMap};
use std::path::PathBuf;
use std::sync::{Arc, Mutex, Weak};
use std::time::Duration;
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

/// The phone's owner is the only principal; there is nobody to audit.
struct NoAudit;
impl AuditSink for NoAudit {
    fn record(&self, _: AuditEntry) {}
}

struct Local {
    app: App,
    changed: UnboundedReceiver<String>,
    rt: Runtime,
    dir: PathBuf,
    saved: HashMap<String, u64>,
    listener: Arc<dyn ClientListener>,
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
    inner: Arc<Mutex<Local>>,
}

#[uniffi::export]
pub fn start_local(
    dir: String,
    listener: Arc<dyn ClientListener>,
) -> Result<Arc<LocalEngine>, crate::FfiError> {
    let dir = PathBuf::from(dir);
    std::fs::create_dir_all(&dir).map_err(crate::fail)?;
    let (mut app, changed) = App::new(Box::new(NoApprover), Arc::new(NoAudit));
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
    };
    // What was just loaded is already on disk.
    local.saved = local
        .app
        .persisted()
        .into_iter()
        .map(|(n, rev, _)| (n, rev))
        .collect();
    let inner = Arc::new(Mutex::new(local));
    spawn_ticker(Arc::downgrade(&inner));
    Ok(Arc::new(LocalEngine { inner }))
}

/// Advances timers once a second; stops when the engine is dropped.
fn spawn_ticker(inner: Weak<Mutex<Local>>) {
    std::thread::spawn(move || loop {
        std::thread::sleep(Duration::from_secs(1));
        let Some(inner) = inner.upgrade() else { return };
        let (events, listener) = {
            let mut l = inner.lock().unwrap();
            l.app.tick(now_ms());
            (l.settle(), l.listener.clone())
        };
        events.into_iter().for_each(|e| listener.on_event(e));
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
            let mut l = self.inner.lock().unwrap();
            let Local { app, rt, .. } = &mut *l;
            let res = rt.block_on(app.dispatch(&Principal::LocalUser, &module, &action, &args));
            (res, l.settle(), l.listener.clone())
        };
        events.into_iter().for_each(|e| listener.on_event(e));
        res.err().map(ack_name)
    }

    pub fn snapshot(&self, module: String) -> Option<MirrorRecord> {
        let l = self.inner.lock().unwrap();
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
    use std::sync::Mutex as StdMutex;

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
