use crate::conn::Conn;
use crate::{now_ms, Error, SILENCE};
use focusdesk_protocol::{AckError, Message, PV};
use serde_json::Value;
use std::collections::VecDeque;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::sync::mpsc;
use tokio::time::{sleep_until, timeout, Instant};

const ACK_CACHE: usize = 256;

pub trait HostApp: Send {
    /// `(rev, state)` of a module, or `None` if unknown.
    fn snapshot(&self, module: &str) -> Option<(u64, Value)>;
    fn command(&mut self, module: &str, action: &str, args: &Value) -> Result<(), AckError>;
}

/// Owns the app and the ack cache, so both outlive a single connection.
pub struct Host<A> {
    pub app: A,
    host_id: String,
    name: String,
    min: u32,
    acks: VecDeque<(String, Message)>,
}

impl<A: HostApp> Host<A> {
    pub fn new(app: A, host_id: impl Into<String>, name: impl Into<String>) -> Self {
        Host { app, host_id: host_id.into(), name: name.into(), min: PV, acks: VecDeque::new() }
    }

    /// Raises the minimum client `pv` accepted; older clients get `updateRequired`.
    pub fn set_min(&mut self, min: u32) {
        self.min = min;
    }

    /// Serves one connection. `updates` carries module names whose state changed on the host.
    pub async fn serve<T>(
        &mut self,
        io: T,
        updates: &mut mpsc::UnboundedReceiver<String>,
    ) -> Result<(), Error>
    where
        T: AsyncRead + AsyncWrite + Send + 'static,
    {
        let mut conn = Conn::new(io);
        let first = timeout(SILENCE, conn.recv()).await.map_err(|_| Error::Timeout)??;
        let Message::Hello { pv, mut features, .. } = first else {
            return Err(Error::Handshake("expected hello"));
        };
        conn.send(&Message::Welcome {
            pv: PV,
            min: self.min,
            host_id: self.host_id.clone(),
            name: self.name.clone(),
        })
        .await?;
        if pv < self.min {
            conn.send(&Message::UpdateRequired { message: "update the app".into() }).await?;
            return Err(Error::UpdateRequired);
        }
        for m in &features {
            self.send_snapshot(&mut conn, m).await?;
        }

        let mut deadline = Instant::now() + SILENCE;
        loop {
            tokio::select! {
                m = conn.recv() => {
                    deadline = Instant::now() + SILENCE;
                    match m? {
                        Message::Ping { t } => conn.send(&Message::Pong { t, mt: now_ms() }).await?,
                        Message::Hello { features: f, .. } => features = f,
                        Message::Sync { module } => match module {
                            Some(m) if features.contains(&m) => self.send_snapshot(&mut conn, &m).await?,
                            Some(_) => {}
                            None => for m in &features { self.send_snapshot(&mut conn, m).await?; },
                        },
                        Message::Cmd { id, module, action, args } => {
                            self.handle_cmd(&mut conn, id, module, action, args).await?;
                        }
                        Message::Closing => return Ok(()),
                        _ => {}
                    }
                }
                Some(m) = updates.recv() => {
                    if features.contains(&m) {
                        self.send_snapshot(&mut conn, &m).await?;
                    }
                }
                _ = sleep_until(deadline) => return Err(Error::Timeout),
            }
        }
    }

    async fn handle_cmd<T: AsyncRead + AsyncWrite + Send + 'static>(
        &mut self,
        conn: &mut Conn<T>,
        id: String,
        module: String,
        action: String,
        args: Value,
    ) -> Result<(), Error> {
        if let Some((_, ack)) = self.acks.iter().find(|(k, _)| *k == id) {
            // Resent after a reconnect: answer again, never apply twice.
            return conn.send(ack).await;
        }
        let res = self.app.command(&module, &action, &args);
        let ack = Message::Ack { cmd_id: id.clone(), ok: res.is_ok(), error: res.err() };
        if self.acks.len() == ACK_CACHE {
            self.acks.pop_front();
        }
        self.acks.push_back((id, ack.clone()));
        conn.send(&ack).await?;
        self.send_snapshot(conn, &module).await
    }

    async fn send_snapshot<T: AsyncRead + AsyncWrite + Send + 'static>(
        &self,
        conn: &mut Conn<T>,
        module: &str,
    ) -> Result<(), Error> {
        if let Some((rev, state)) = self.app.snapshot(module) {
            conn.send(&Message::Snapshot { module: module.into(), rev, host_now: now_ms(), state }).await?;
        }
        Ok(())
    }
}
