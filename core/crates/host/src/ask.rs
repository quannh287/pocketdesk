//! Questions for the person at the Mac. The engine emits a `HostEvent` with an id; the UI shows
//! a dialog and calls `HostEngine::resolve(id, answer)`.

use crate::{store::Device, HostEvent};
use pocketdesk_app::{ApprovalRequest, Approver, BoxFuture, Principal};
use pocketdesk_session::pair::hex;
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::{mpsc, oneshot};
use tokio::time::timeout;

pub(crate) struct Asker {
    events: mpsc::UnboundedSender<HostEvent>,
    devices: Arc<Mutex<Vec<Device>>>,
    pending: Mutex<HashMap<u64, oneshot::Sender<bool>>>,
    next: AtomicU64,
    /// Without a UI nobody can answer: approvals are refused, pairing is accepted (the invite was the consent).
    interactive: bool,
}

impl Asker {
    pub fn new(
        events: mpsc::UnboundedSender<HostEvent>,
        devices: Arc<Mutex<Vec<Device>>>,
        interactive: bool,
    ) -> Arc<Asker> {
        Arc::new(Asker {
            events,
            devices,
            pending: Mutex::default(),
            next: AtomicU64::new(1),
            interactive,
        })
    }

    pub fn resolve(&self, id: u64, answer: bool) {
        if let Some(tx) = self.pending.lock().unwrap().remove(&id) {
            let _ = tx.send(answer);
        }
    }

    async fn ask(&self, wait: Duration, event: impl FnOnce(u64) -> HostEvent) -> bool {
        let id = self.next.fetch_add(1, Ordering::Relaxed);
        let (tx, rx) = oneshot::channel();
        self.pending.lock().unwrap().insert(id, tx);
        if self.events.send(event(id)).is_err() {
            self.pending.lock().unwrap().remove(&id);
            return false;
        }
        let answer = timeout(wait, rx).await.is_ok_and(|a| a.unwrap_or(false));
        self.pending.lock().unwrap().remove(&id);
        answer
    }

    pub async fn confirm_pairing(&self, device: &str, fp: &str) -> bool {
        if !self.interactive {
            return true;
        }
        self.ask(Duration::from_secs(60), |id| HostEvent::PairRequested {
            id,
            device: device.into(),
            fp: fp.into(),
        })
        .await
    }

    fn device_name(&self, who: &Principal) -> String {
        match who {
            Principal::Device(fp) => self
                .devices
                .lock()
                .unwrap()
                .iter()
                .find(|d| hex(&d.fp) == *fp)
                .map_or_else(|| fp[..8.min(fp.len())].to_string(), |d| d.name.clone()),
            Principal::Agent(a) => a.clone(),
            Principal::LocalUser => "local".into(),
        }
    }
}

pub(crate) struct AskApprover(pub Arc<Asker>);

impl Approver for AskApprover {
    fn approve<'a>(&'a self, req: &'a ApprovalRequest) -> BoxFuture<'a, bool> {
        Box::pin(async move {
            if !self.0.interactive {
                return false;
            }
            let device = self.0.device_name(&req.principal);
            // Slightly under the bus's own timeout so a late answer never lands on a dropped request.
            self.0
                .ask(
                    pocketdesk_app::APPROVAL_TIMEOUT - Duration::from_secs(1),
                    |id| HostEvent::ApprovalRequested {
                        id,
                        device,
                        module: req.module.clone(),
                        action: req.action.clone(),
                    },
                )
                .await
        })
    }
}
