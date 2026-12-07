use crate::conn::Conn;
use crate::{Error, HANDSHAKE, PING_EVERY, SILENCE};
use pocketdesk_protocol::{Message, Panel, PV};
use std::collections::HashMap;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::sync::mpsc;
use tokio::time::{interval, sleep_until, timeout, Instant};

pub struct ClientInfo {
    pub id: String,
    pub name: String,
    pub panel: Panel,
    pub features: Vec<String>,
}

/// Runs one connection. Forwards host messages to `events`; sends whatever arrives on
/// `outgoing` (cmd, sync, hello on resize). Returns `Ok` on a clean close.
pub async fn run_client<T>(
    io: T,
    info: &ClientInfo,
    outgoing: &mut mpsc::UnboundedReceiver<Message>,
    events: &mpsc::UnboundedSender<Message>,
) -> Result<(), Error>
where
    T: AsyncRead + AsyncWrite + Send + 'static,
{
    let mut conn = Conn::new(io);
    conn.send(&Message::Hello {
        pv: PV,
        id: info.id.clone(),
        name: info.name.clone(),
        panel: info.panel.clone(),
        features: info.features.clone(),
    })
    .await?;
    let welcome = timeout(HANDSHAKE, conn.recv())
        .await
        .map_err(|_| Error::Timeout)??;
    match &welcome {
        Message::Welcome { min, .. } if *min > PV => return Err(Error::UpdateRequired),
        Message::Welcome { .. } => {}
        Message::UpdateRequired { .. } => return Err(Error::UpdateRequired),
        _ => return Err(Error::Handshake("expected welcome")),
    }
    let _ = events.send(welcome);

    let start = Instant::now();
    let mut revs: HashMap<String, u64> = HashMap::new();
    let mut ping = interval(PING_EVERY);
    let mut deadline = Instant::now() + SILENCE;
    loop {
        tokio::select! {
            m = conn.recv() => {
                deadline = Instant::now() + SILENCE;
                let msg = m?;
                match &msg {
                    Message::Pong { .. } => {}
                    Message::Closing => return Ok(()),
                    Message::UpdateRequired { .. } => {
                        let _ = events.send(msg);
                        return Err(Error::UpdateRequired);
                    }
                    Message::Snapshot { module, rev, .. } => {
                        // Drop stale snapshots within a session.
                        if revs.get(module).is_some_and(|r| rev < r) { continue; }
                        revs.insert(module.clone(), *rev);
                        let _ = events.send(msg);
                    }
                    _ => { let _ = events.send(msg); }
                }
            }
            o = outgoing.recv() => match o {
                Some(m) => conn.send(&m).await?,
                None => { conn.send(&Message::Closing).await?; return Ok(()); }
            },
            _ = ping.tick() => {
                conn.send(&Message::Ping { t: start.elapsed().as_millis() as i64 }).await?;
            }
            _ = sleep_until(deadline) => return Err(Error::Timeout),
        }
    }
}
