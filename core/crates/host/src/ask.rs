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

/// Lines of a dialog; the rest is counted.
const DETAIL_LINES: usize = 12;

/// Task titles and ADO rows are other people's text: no control characters, short lines.
fn detail(raw: &str) -> String {
    let lines: Vec<&str> = raw.lines().collect();
    let mut out: Vec<String> = lines
        .iter()
        .take(DETAIL_LINES)
        .map(|l| {
            let flat: String = l.chars().filter(|c| !c.is_control()).collect();
            match flat.char_indices().nth(120) {
                Some((i, _)) => format!("{}…", &flat[..i]),
                None => flat,
            }
        })
        .collect();
    if lines.len() > DETAIL_LINES {
        out.push(format!("… +{}", lines.len() - DETAIL_LINES));
    }
    out.join("\n")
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
                        detail: req.detail.as_deref().map(detail),
                    },
                )
                .await
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_long_question_is_counted_not_shown() {
        let raw = vec!["x".repeat(200); 20].join("\n");
        let text = detail(&raw);
        assert_eq!(text.lines().count(), DETAIL_LINES + 1);
        assert!(text.ends_with("+8"));
        assert!(text.lines().all(|l| l.chars().count() <= 121));
    }
}
