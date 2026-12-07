//! LAN transport: the phone listens and advertises over mDNS, the host browses and dials.
//! Streams come back raw; TLS and the session run on top (docs/adr/0003).

use mdns_sd::{ServiceDaemon, ServiceEvent, ServiceInfo};
use std::collections::HashMap;
use std::io;
use std::net::SocketAddr;
use std::time::Duration;
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::mpsc;

pub const SERVICE: &str = "_pocketdesk._tcp.local.";
pub const CONNECT_TIMEOUT: Duration = Duration::from_secs(5);

/// Binds a TCP listener on all interfaces; `port` 0 picks a free one.
pub async fn bind(port: u16) -> io::Result<(TcpListener, u16)> {
    let l = TcpListener::bind(("0.0.0.0", port)).await?;
    let p = l.local_addr()?.port();
    Ok((l, p))
}

/// Accepts one connection with `TCP_NODELAY` set.
pub async fn accept(l: &TcpListener) -> io::Result<TcpStream> {
    let (s, _) = l.accept().await?;
    s.set_nodelay(true)?;
    Ok(s)
}

/// Host side: connect with a timeout and `TCP_NODELAY`.
pub async fn dial(addr: SocketAddr) -> io::Result<TcpStream> {
    let s = tokio::time::timeout(CONNECT_TIMEOUT, TcpStream::connect(addr))
        .await
        .map_err(|_| io::Error::new(io::ErrorKind::TimedOut, "connect timed out"))??;
    s.set_nodelay(true)?;
    Ok(s)
}

fn mdns_err(e: mdns_sd::Error) -> io::Error {
    io::Error::other(e.to_string())
}

/// Keeps the advertisement alive; dropping it withdraws the service.
pub struct Advertiser {
    daemon: ServiceDaemon,
}

impl Drop for Advertiser {
    fn drop(&mut self) {
        let _ = self.daemon.shutdown();
    }
}

/// Phone side. `pair` marks a phone that wants to be paired right now.
pub fn advertise(id: &str, pv: u32, pair: bool, port: u16) -> io::Result<Advertiser> {
    let daemon = ServiceDaemon::new().map_err(mdns_err)?;
    let props = HashMap::from([
        ("id".to_string(), id.to_string()),
        ("pv".to_string(), pv.to_string()),
        ("pair".to_string(), (pair as u8).to_string()),
    ]);
    let host = format!("pocketdesk-{id}.local.");
    let info = ServiceInfo::new(SERVICE, id, &host, "", port, props)
        .map_err(mdns_err)?
        .enable_addr_auto();
    daemon.register(info).map_err(mdns_err)?;
    Ok(Advertiser { daemon })
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Discovered {
    pub id: String,
    pub addr: SocketAddr,
    pub pair: bool,
    pub pv: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Found {
    Up(Discovered),
    Down(String),
}

pub struct Browser {
    pub events: mpsc::UnboundedReceiver<Found>,
    daemon: ServiceDaemon,
}

impl Drop for Browser {
    fn drop(&mut self) {
        let _ = self.daemon.shutdown();
    }
}

/// Host side: one `Up` per resolved address of every phone service, `Down(id)` when it leaves.
pub fn browse() -> io::Result<Browser> {
    let daemon = ServiceDaemon::new().map_err(mdns_err)?;
    let rx = daemon.browse(SERVICE).map_err(mdns_err)?;
    let (tx, events) = mpsc::unbounded_channel();
    tokio::spawn(async move {
        while let Ok(ev) = rx.recv_async().await {
            match ev {
                ServiceEvent::ServiceResolved(info) => {
                    let prop = |k: &str| info.get_property_val_str(k).map(str::to_string);
                    let Some(id) = prop("id") else { continue };
                    let pair = prop("pair").as_deref() == Some("1");
                    let pv = prop("pv").and_then(|v| v.parse().ok()).unwrap_or(1);
                    for ip in info.get_addresses() {
                        let addr = SocketAddr::new(ip.to_ip_addr(), info.get_port());
                        if tx
                            .send(Found::Up(Discovered {
                                id: id.clone(),
                                addr,
                                pair,
                                pv,
                            }))
                            .is_err()
                        {
                            return;
                        }
                    }
                }
                ServiceEvent::ServiceRemoved(_, fullname) => {
                    // The instance name is the phone id: "<id>._pocketdesk._tcp.local."
                    if let Some(id) = fullname.strip_suffix(&format!(".{SERVICE}")) {
                        let _ = tx.send(Found::Down(id.to_string()));
                    }
                }
                _ => {}
            }
        }
    });
    Ok(Browser { events, daemon })
}
