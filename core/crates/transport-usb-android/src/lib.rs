//! Android over USB: `adb forward` makes the phone's fixed listener port reachable on 127.0.0.1,
//! so the host dials it like any other candidate. AOA stays the fallback (ADR 0003).

use std::collections::HashMap;
use std::io;
use std::net::{Ipv4Addr, SocketAddr};
use std::path::PathBuf;
use std::process::Stdio;
use std::time::Duration;
use tokio::process::Command;
use tokio::sync::mpsc;
use tokio::time::{sleep, timeout};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum UsbEvent {
    Up { serial: String, addr: SocketAddr },
    Down { serial: String },
    Error(String),
}

/// Serials in the `device` state; `unauthorized`/`offline` phones cannot be forwarded.
pub fn parse_devices(out: &str) -> Vec<String> {
    out.lines()
        .skip_while(|l| !l.starts_with("List of devices"))
        .skip(1)
        .filter_map(|l| {
            let mut it = l.split_whitespace();
            match (it.next(), it.next()) {
                (Some(serial), Some("device")) => Some(serial.to_string()),
                _ => None,
            }
        })
        .collect()
}

/// `serial → local port` for forwards that target `remote`, from `adb forward --list`.
pub fn parse_forwards(out: &str, remote: u16) -> HashMap<String, u16> {
    out.lines()
        .filter_map(|l| {
            let mut it = l.split_whitespace();
            let (serial, local, rem) = (it.next()?, it.next()?, it.next()?);
            (rem == format!("tcp:{remote}")).then_some(())?;
            Some((
                serial.to_string(),
                local.strip_prefix("tcp:")?.parse().ok()?,
            ))
        })
        .collect()
}

pub struct Adb {
    bin: PathBuf,
}

impl Adb {
    /// The SDK vars, then where each platform installs the SDK, then PATH. An .app launched from
    /// Finder inherits neither the vars nor the shell PATH, so PATH alone never finds adb there.
    pub fn locate() -> Adb {
        let home = std::env::var("HOME").unwrap_or_default();
        let bin = ["ANDROID_HOME", "ANDROID_SDK_ROOT"]
            .iter()
            .filter_map(|v| std::env::var(v).ok())
            .map(PathBuf::from)
            .chain(
                ["Library/Android/sdk", "Android/Sdk"]
                    .iter()
                    .map(|p| PathBuf::from(&home).join(p)),
            )
            .map(|sdk| sdk.join("platform-tools/adb"))
            .chain(
                ["/opt/homebrew/bin/adb", "/usr/local/bin/adb"]
                    .iter()
                    .map(PathBuf::from),
            )
            .find(|p| p.exists())
            .unwrap_or_else(|| PathBuf::from("adb"));
        Adb { bin }
    }

    async fn run(&self, args: &[&str]) -> io::Result<String> {
        // Bounded: a hung adb server must not stall the watcher.
        let out = timeout(
            Duration::from_secs(10),
            Command::new(&self.bin)
                .args(args)
                .stdin(Stdio::null())
                .kill_on_drop(true)
                .output(),
        )
        .await
        .map_err(|_| io::Error::new(io::ErrorKind::TimedOut, "adb timed out"))??;
        if out.status.success() {
            Ok(String::from_utf8_lossy(&out.stdout).into_owned())
        } else {
            Err(io::Error::other(
                String::from_utf8_lossy(&out.stderr).trim().to_string(),
            ))
        }
    }

    pub async fn devices(&self) -> io::Result<Vec<String>> {
        Ok(parse_devices(&self.run(&["devices"]).await?))
    }

    pub async fn forwards(&self, remote: u16) -> io::Result<HashMap<String, u16>> {
        Ok(parse_forwards(
            &self.run(&["forward", "--list"]).await?,
            remote,
        ))
    }

    /// Lets adb pick the local port (`tcp:0`) and returns it.
    pub async fn forward(&self, serial: &str, remote: u16) -> io::Result<u16> {
        let out = self
            .run(&["-s", serial, "forward", "tcp:0", &format!("tcp:{remote}")])
            .await?;
        out.trim()
            .parse()
            .map_err(|_| io::Error::other(format!("unexpected adb output: {out:?}")))
    }
}

/// Polls adb and reports phones as they appear, disappear or lose their forward.
/// Returns when the receiver is dropped. A missing adb is reported once, then retried quietly.
pub async fn watch(adb: Adb, remote_port: u16, events: mpsc::UnboundedSender<UsbEvent>) {
    let mut known: HashMap<String, u16> = HashMap::new();
    let mut complained = false;
    loop {
        match adb.devices().await {
            Ok(serials) => {
                complained = false;
                let forwards = adb.forwards(remote_port).await.unwrap_or_default();
                for gone in known
                    .keys()
                    .filter(|s| !serials.contains(s))
                    .cloned()
                    .collect::<Vec<_>>()
                {
                    known.remove(&gone);
                    if events.send(UsbEvent::Down { serial: gone }).is_err() {
                        return;
                    }
                }
                for serial in serials {
                    // adb forgets forwards when its server restarts, so re-check them each round.
                    let port = match forwards.get(&serial) {
                        Some(p) => Ok(*p),
                        None => adb.forward(&serial, remote_port).await,
                    };
                    let ev = match port {
                        Ok(p) if known.get(&serial) != Some(&p) => {
                            known.insert(serial.clone(), p);
                            Some(UsbEvent::Up {
                                serial,
                                addr: SocketAddr::from((Ipv4Addr::LOCALHOST, p)),
                            })
                        }
                        Ok(_) => None,
                        Err(e) => Some(UsbEvent::Error(format!(
                            "adb forward for {serial} failed: {e}"
                        ))),
                    };
                    if ev.is_some_and(|e| events.send(e).is_err()) {
                        return;
                    }
                }
            }
            Err(e) if !complained => {
                complained = true;
                if events
                    .send(UsbEvent::Error(format!("adb unavailable: {e}")))
                    .is_err()
                {
                    return;
                }
            }
            Err(_) => {}
        }
        sleep(Duration::from_secs(2)).await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_ready_devices_are_listed() {
        let out = "List of devices attached\n2B141JEGR01890\tdevice\nemulator-5554\toffline\nabc\tunauthorized\n\n";
        assert_eq!(parse_devices(out), ["2B141JEGR01890"]);
        assert!(parse_devices("List of devices attached\n\n").is_empty());
    }

    #[test]
    fn forwards_filter_by_remote_port() {
        let out = "2B141JEGR01890 tcp:50123 tcp:47870\n2B141JEGR01890 tcp:50124 tcp:9999\nother tcp:1 tcp:47870\n";
        let f = parse_forwards(out, 47870);
        assert_eq!(f.get("2B141JEGR01890"), Some(&50123));
        assert_eq!(f.len(), 2);
    }
}
