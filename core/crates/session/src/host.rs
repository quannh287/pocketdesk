use crate::conn::Conn;
use crate::{now_ms, Error, HANDSHAKE, SILENCE};
use pocketdesk_protocol::{AckError, Message, PV};
use serde_json::Value;
use std::collections::{BTreeSet, HashMap, VecDeque};
use std::future::Future;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::sync::mpsc;
use tokio::time::{sleep, sleep_until, timeout, Duration, Instant};

const ACK_CACHE: usize = 256;
/// A snapshot the app was too busy to read is retried after this, not dropped.
const RETRY: Duration = Duration::from_millis(50);

pub trait HostApp: Send {
    /// `(rev, state)` of a module, or `None` if unknown.
    fn snapshot(&self, module: &str) -> Option<(u64, Value)>;
    /// The name the phone reports in `hello`, so the host can label the device for a human.
    fn named(&mut self, _peer: &str, _name: &str) {}

    /// `peer` is the authenticated identity of the sender (TLS fingerprint), not `hello.id`.
    /// May await a human; the session keeps answering pings meanwhile.
    fn command(
        &mut self,
        peer: &str,
        module: &str,
        action: &str,
        args: &Value,
    ) -> impl Future<Output = Result<(), AckError>> + Send;
}

struct Cmd {
    id: String,
    module: String,
    action: String,
    args: Value,
}

/// Owns the app and the ack cache, so both outlive a single connection.
pub struct Host<A> {
    pub app: A,
    host_id: String,
    name: String,
    min: u32,
    acks: VecDeque<(String, Message)>,
    /// Last rev sent per module on the current connection, to skip duplicate snapshots.
    sent: HashMap<String, u64>,
}

impl<A: HostApp> Host<A> {
    pub fn new(app: A, host_id: impl Into<String>, name: impl Into<String>) -> Self {
        Host {
            app,
            host_id: host_id.into(),
            name: name.into(),
            min: PV,
            acks: VecDeque::new(),
            sent: HashMap::new(),
        }
    }

    /// Raises the minimum client `pv` accepted; older clients get `updateRequired`.
    pub fn set_min(&mut self, min: u32) {
        self.min = min;
    }

    /// Serves one connection. `updates` carries module names whose state changed on the host.
    pub async fn serve<T>(
        &mut self,
        io: T,
        peer: &str,
        updates: &mut mpsc::UnboundedReceiver<String>,
    ) -> Result<(), Error>
    where
        T: AsyncRead + AsyncWrite + Send + 'static,
    {
        self.sent.clear();
        let mut conn = Conn::new(io);
        let first = timeout(HANDSHAKE, conn.recv())
            .await
            .map_err(|_| Error::Timeout)??;
        let Message::Hello {
            pv,
            mut features,
            name,
            ..
        } = first
        else {
            return Err(Error::Handshake("expected hello"));
        };
        self.app.named(peer, &name);
        conn.send(&Message::Welcome {
            pv: PV,
            min: self.min,
            host_id: self.host_id.clone(),
            name: self.name.clone(),
        })
        .await?;
        if pv < self.min {
            conn.send(&Message::UpdateRequired {
                message: "update the app".into(),
            })
            .await?;
            return Err(Error::UpdateRequired);
        }
        let mut dirty: BTreeSet<String> = BTreeSet::new();
        for m in features.clone() {
            if !self.send_snapshot(&mut conn, &m, true).await? {
                dirty.insert(m);
            }
        }

        let mut deadline = Instant::now() + SILENCE;
        let mut queue: VecDeque<Cmd> = VecDeque::new();
        loop {
            tokio::select! {
                m = conn.recv() => {
                    deadline = Instant::now() + SILENCE;
                    match m? {
                        Message::Ping { t } => conn.send(&Message::Pong { t, mt: now_ms() }).await?,
                        Message::Hello { features: f, .. } => features = f,
                        Message::Sync { module } => match module {
                            Some(m) if features.contains(&m) => { if !self.send_snapshot(&mut conn, &m, true).await? { dirty.insert(m); } }
                            Some(_) => {}
                            None => for m in features.clone() {
                                if !self.send_snapshot(&mut conn, &m, true).await? { dirty.insert(m); }
                            },
                        },
                        Message::Cmd { id, module, action, args } => {
                            queue.push_back(Cmd { id, module, action, args });
                            while let Some(c) = queue.pop_front() {
                                self.handle_cmd(&mut conn, peer, c, &mut queue, &mut deadline, &mut dirty).await?;
                            }
                        }
                        Message::Closing => return Ok(()),
                        _ => {}
                    }
                }
                Some(m) = updates.recv() => {
                    if features.contains(&m) && !self.send_snapshot(&mut conn, &m, false).await? {
                        dirty.insert(m);
                    }
                }
                // The local UI holds the app lock while it notifies, so the change that just
                // happened on the Mac is exactly the one the phone would never hear about.
                _ = sleep(RETRY), if !dirty.is_empty() => {
                    for m in std::mem::take(&mut dirty) {
                        if !self.send_snapshot(&mut conn, &m, true).await? {
                            dirty.insert(m);
                        }
                    }
                }
                _ = sleep_until(deadline) => return Err(Error::Timeout),
            }
        }
    }

    async fn handle_cmd<T: AsyncRead + AsyncWrite + Send + 'static>(
        &mut self,
        conn: &mut Conn<T>,
        peer: &str,
        c: Cmd,
        queue: &mut VecDeque<Cmd>,
        deadline: &mut Instant,
        dirty: &mut BTreeSet<String>,
    ) -> Result<(), Error> {
        if let Some((_, ack)) = self.acks.iter().find(|(k, _)| *k == c.id) {
            // Resent after a reconnect: answer again, never apply twice.
            return conn.send(ack).await;
        }
        let res = {
            let fut = self.app.command(peer, &c.module, &c.action, &c.args);
            tokio::pin!(fut);
            // The command may wait on a human; keep the link alive meanwhile.
            loop {
                tokio::select! {
                    r = &mut fut => break r,
                    m = conn.recv() => {
                        *deadline = Instant::now() + SILENCE;
                        match m? {
                            Message::Ping { t } => conn.send(&Message::Pong { t, mt: now_ms() }).await?,
                            Message::Cmd { id, module, action, args } => queue.push_back(Cmd { id, module, action, args }),
                            Message::Closing => return Err(Error::Closed),
                            _ => {}
                        }
                    }
                    _ = sleep_until(*deadline) => return Err(Error::Timeout),
                }
            }
        };
        let ack = Message::Ack {
            cmd_id: c.id.clone(),
            ok: res.is_ok(),
            error: res.err(),
        };
        if self.acks.len() == ACK_CACHE {
            self.acks.pop_front();
        }
        self.acks.push_back((c.id, ack.clone()));
        conn.send(&ack).await?;
        // A refused or failed command leaves state untouched, so there is nothing new to show.
        if matches!(ack, Message::Ack { ok: true, .. })
            && !self.send_snapshot(conn, &c.module, false).await?
        {
            dirty.insert(c.module);
        }
        Ok(())
    }

    /// `force` resends the current rev (resync); otherwise an unchanged rev is skipped.
    async fn send_snapshot<T: AsyncRead + AsyncWrite + Send + 'static>(
        &mut self,
        conn: &mut Conn<T>,
        module: &str,
        force: bool,
    ) -> Result<bool, Error> {
        let Some((rev, state)) = self.app.snapshot(module) else {
            return Ok(false);
        };
        if !force && self.sent.get(module) == Some(&rev) {
            return Ok(true);
        }
        self.sent.insert(module.to_string(), rev);
        conn.send(&Message::Snapshot {
            module: module.into(),
            rev,
            host_now: now_ms(),
            state,
        })
        .await?;
        Ok(true)
    }
}
