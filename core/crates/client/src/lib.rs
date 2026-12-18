//! Phone-side engine: listens, advertises, pairs, runs the session, and mirrors host state.
//! UI layers read `snapshot()` and call `send()`; they never touch sockets or TLS.

use pocketdesk_protocol::{AckError, Message, Panel};
use pocketdesk_session::now_ms;
use pocketdesk_session::pair::{client_pair, Invite};
use pocketdesk_session::tls::{self, Fp, Identity, Trust};
use pocketdesk_session::{run_client, ClientInfo, Error};
use pocketdesk_transport_lan as lan;
use serde_json::Value;
use std::collections::HashMap;
use std::io;
use std::sync::atomic::{AtomicI64, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Instant;
use tokio::sync::{mpsc, watch, Notify};
use tokio::task::JoinHandle;

pub struct ClientConfig {
    pub id: String,
    pub name: String,
    pub panel: Panel,
    pub features: Vec<String>,
    pub identity: Identity,
    /// 0 picks a free port; USB forwarding needs a fixed one.
    pub port: u16,
    pub host: Option<PairedHost>,
    /// Set while waiting to be paired (the QR the user scanned).
    pub invite: Option<Invite>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PairedHost {
    pub host_id: String,
    pub fp: Fp,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ConnState {
    Waiting,
    Connected,
    UpdateRequired,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    Connection(ConnState),
    Snapshot {
        module: String,
    },
    Ack {
        cmd_id: String,
        ok: bool,
        error: Option<AckError>,
    },
    /// Pairing succeeded; the app must persist the host.
    Paired(PairedHost),
    /// `detail` is technical English for the log; the UI words it from `kind`.
    Error {
        kind: ErrorKind,
        detail: String,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ErrorKind {
    InviteExpired,
    LanFailed,
    /// The listener could not take one connection; it retries after a second.
    AcceptFailed,
    PairFailed,
    SessionEnded,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Mirror {
    pub rev: u64,
    pub host_now: i64,
    pub state: Value,
}

struct Shared {
    id: String,
    name: String,
    panel: Panel,
    features: Vec<String>,
    identity: Identity,
    port: u16,
    host: Mutex<Option<PairedHost>>,
    invite: Mutex<Option<Invite>>,
    /// Commands not yet acked, in send order; replayed with the same id after a reconnect.
    pending: Mutex<Vec<(String, Message)>>,
    out: Mutex<Option<(u64, mpsc::UnboundedSender<Message>)>>,
    mirror: Mutex<HashMap<String, Mirror>>,
    offset: AtomicI64,
    start: Instant,
    events: mpsc::UnboundedSender<Event>,
    generation: watch::Sender<u64>,
    advertiser: Mutex<Option<lan::Advertiser>>,
    /// Wakes the accept loop when an invite arrives, so it re-arms its expiry deadline.
    wake: Notify,
    prefix: String,
    counter: AtomicU64,
}

pub struct ClientEngine {
    shared: Arc<Shared>,
    task: JoinHandle<()>,
    port: u16,
}

impl Drop for ClientEngine {
    fn drop(&mut self) {
        self.task.abort();
    }
}

impl Shared {
    fn emit(&self, e: Event) {
        let _ = self.events.send(e);
    }

    fn fail(&self, kind: ErrorKind, detail: impl std::fmt::Display) {
        self.emit(Event::Error {
            kind,
            detail: detail.to_string(),
        });
    }

    fn local_now(&self) -> i64 {
        self.start.elapsed().as_millis() as i64
    }

    /// Drops an expired invite, so the phone stops advertising `pair=1` and stops accepting the window.
    fn expire_invite(&self) -> bool {
        let mut inv = self.invite.lock().unwrap();
        if !inv.as_ref().is_some_and(|i| i.expired(now_ms())) {
            return false;
        }
        *inv = None;
        drop(inv);
        self.advertise(self.port);
        self.fail(ErrorKind::InviteExpired, "invite expired");
        true
    }

    fn advertise(&self, port: u16) {
        let pair = self.invite.lock().unwrap().is_some();
        match lan::advertise(&self.id, pocketdesk_protocol::PV, pair, port) {
            Ok(a) => *self.advertiser.lock().unwrap() = Some(a),
            Err(e) => self.fail(ErrorKind::LanFailed, format!("mDNS advertise: {e}")),
        }
    }
}

impl ClientEngine {
    pub async fn start(
        cfg: ClientConfig,
    ) -> io::Result<(ClientEngine, mpsc::UnboundedReceiver<Event>)> {
        let (listener, port) = lan::bind(cfg.port).await?;
        let (events, rx) = mpsc::unbounded_channel();
        let shared = Arc::new(Shared {
            id: cfg.id,
            name: cfg.name,
            panel: cfg.panel,
            features: cfg.features,
            identity: cfg.identity,
            port,
            host: Mutex::new(cfg.host),
            invite: Mutex::new(cfg.invite),
            pending: Mutex::new(vec![]),
            out: Mutex::new(None),
            mirror: Mutex::new(HashMap::new()),
            offset: AtomicI64::new(0),
            start: Instant::now(),
            events,
            generation: watch::channel(0).0,
            advertiser: Mutex::new(None),
            wake: Notify::new(),
            prefix: format!("{:016x}", rand::random::<u64>()),
            counter: AtomicU64::new(0),
        });
        shared.advertise(port);
        shared.emit(Event::Connection(ConnState::Waiting));
        let sh = shared.clone();
        let task = tokio::spawn(async move {
            loop {
                let until = sh
                    .invite
                    .lock()
                    .unwrap()
                    .as_ref()
                    .map(|i| i.remaining(now_ms()));
                let accepted = match until {
                    Some(w) => tokio::select! {
                        r = lan::accept(&listener) => Some(r),
                        _ = tokio::time::sleep(w) => { sh.expire_invite(); None }
                        _ = sh.wake.notified() => None,
                    },
                    None => tokio::select! {
                        r = lan::accept(&listener) => Some(r),
                        _ = sh.wake.notified() => None,
                    },
                };
                match accepted {
                    Some(Ok(tcp)) => {
                        tokio::spawn(handle(sh.clone(), tcp));
                    }
                    Some(Err(e)) => {
                        sh.fail(ErrorKind::AcceptFailed, e);
                        tokio::time::sleep(std::time::Duration::from_secs(1)).await;
                    }
                    None => {}
                }
            }
        });
        Ok((ClientEngine { shared, task, port }, rx))
    }

    pub fn port(&self) -> u16 {
        self.port
    }

    /// Queues a command and returns its id; it survives reconnects until acked.
    pub fn send(&self, module: &str, action: &str, args: Value) -> String {
        let sh = &self.shared;
        let id = format!(
            "{}-{}",
            sh.prefix,
            sh.counter.fetch_add(1, Ordering::SeqCst)
        );
        let msg = Message::Cmd {
            id: id.clone(),
            module: module.into(),
            action: action.into(),
            args,
        };
        let mut pending = sh.pending.lock().unwrap();
        pending.push((id.clone(), msg.clone()));
        if let Some((_, tx)) = &*sh.out.lock().unwrap() {
            let _ = tx.send(msg);
        }
        id
    }

    pub fn snapshot(&self, module: &str) -> Option<Mirror> {
        self.shared.mirror.lock().unwrap().get(module).cloned()
    }

    /// Estimated host clock now (ms), for timers: `endsAt − host_now_ms()`.
    pub fn host_now_ms(&self) -> i64 {
        self.shared.local_now() + self.shared.offset.load(Ordering::SeqCst)
    }

    pub fn paired_host(&self) -> Option<PairedHost> {
        self.shared.host.lock().unwrap().clone()
    }

    /// Starts waiting for a host to pair with, using the scanned invite.
    pub fn begin_pairing(&self, invite: Invite) {
        *self.shared.invite.lock().unwrap() = Some(invite);
        self.shared.advertise(self.shared.port);
        self.shared.wake.notify_one();
    }

    /// Forgets the host: no further sessions are accepted until paired again.
    pub fn forget_host(&self) {
        *self.shared.host.lock().unwrap() = None;
        self.shared.generation.send_modify(|g| *g += 1);
    }
}

async fn handle(sh: Arc<Shared>, tcp: tokio::net::TcpStream) {
    let me = sh.identity.fp();
    // The timer may not have run (app restarted with a saved invite); never pair on a stale one.
    sh.expire_invite();
    let invite = sh.invite.lock().unwrap().clone();
    if let Some(inv) = invite {
        let res = async {
            let (tls, _) = tls::accept(tcp, &sh.identity, Trust::Only(vec![inv.host_fp])).await?;
            client_pair(tls, &inv, &me).await
        }
        .await;
        match res {
            Ok(()) => {
                let host = PairedHost {
                    host_id: inv.host_id.clone(),
                    fp: inv.host_fp,
                };
                *sh.host.lock().unwrap() = Some(host.clone());
                *sh.invite.lock().unwrap() = None;
                sh.advertise(sh.port);
                sh.emit(Event::Paired(host));
            }
            Err(e) => sh.fail(ErrorKind::PairFailed, e),
        }
        return;
    }
    let Some(host) = sh.host.lock().unwrap().clone() else {
        return;
    };
    // A peer that is not the pinned host fails here and never disturbs a live session.
    let Ok((tls, _)) = tls::accept(tcp, &sh.identity, Trust::Only(vec![host.fp])).await else {
        return;
    };
    session(sh, tls).await;
}

async fn session<T>(sh: Arc<Shared>, io: T)
where
    T: tokio::io::AsyncRead + tokio::io::AsyncWrite + Send + 'static,
{
    let mut my_gen = 0;
    sh.generation.send_modify(|g| {
        *g += 1;
        my_gen = *g;
    });
    let (tx, mut rx) = mpsc::unbounded_channel();
    {
        // Replay and publish the sender under the same lock `send` takes, so no command slips between.
        let pending = sh.pending.lock().unwrap();
        for (_, m) in pending.iter() {
            let _ = tx.send(m.clone());
        }
        *sh.out.lock().unwrap() = Some((my_gen, tx));
    }
    let (ev_tx, mut ev_rx) = mpsc::unbounded_channel();
    let fwd = tokio::spawn({
        let sh = sh.clone();
        async move {
            while let Some(m) = ev_rx.recv().await {
                forward(&sh, m);
            }
        }
    });
    let info = ClientInfo {
        id: sh.id.clone(),
        name: sh.name.clone(),
        panel: sh.panel.clone(),
        features: sh.features.clone(),
    };
    let mut gen_rx = sh.generation.subscribe();
    let replaced = async {
        while *gen_rx.borrow() == my_gen {
            if gen_rx.changed().await.is_err() {
                break;
            }
        }
    };
    let res = tokio::select! {
        r = run_client(io, &info, &mut rx, &ev_tx) => Some(r),
        _ = replaced => None,
    };
    drop(ev_tx);
    let _ = fwd.await;
    let mut out = sh.out.lock().unwrap();
    if out.as_ref().is_some_and(|(g, _)| *g == my_gen) {
        *out = None;
    }
    drop(out);
    // A replaced session is followed by the new one's own events.
    if let Some(r) = res {
        match r {
            Err(Error::UpdateRequired) => sh.emit(Event::Connection(ConnState::UpdateRequired)),
            Err(e) => {
                sh.fail(ErrorKind::SessionEnded, e);
                sh.emit(Event::Connection(ConnState::Waiting));
            }
            Ok(()) => sh.emit(Event::Connection(ConnState::Waiting)),
        }
    }
}

fn forward(sh: &Shared, m: Message) {
    match m {
        Message::Welcome { .. } => sh.emit(Event::Connection(ConnState::Connected)),
        Message::Snapshot {
            module,
            rev,
            host_now,
            state,
        } => {
            sh.offset.store(host_now - sh.local_now(), Ordering::SeqCst);
            sh.mirror.lock().unwrap().insert(
                module.clone(),
                Mirror {
                    rev,
                    host_now,
                    state,
                },
            );
            sh.emit(Event::Snapshot { module });
        }
        Message::Ack { cmd_id, ok, error } => {
            sh.pending.lock().unwrap().retain(|(id, _)| *id != cmd_id);
            sh.emit(Event::Ack { cmd_id, ok, error });
        }
        _ => {}
    }
}
