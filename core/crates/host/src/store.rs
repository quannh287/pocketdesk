//! Small JSON files under the data dir; writes are atomic (temp file + rename).

use pocketdesk_session::pair::{hex, unhex};
use pocketdesk_session::tls::{Fp, Identity};
use serde_json::{json, Value};
use std::io;
use std::path::Path;

pub fn write_atomic(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let tmp = path.with_extension("tmp");
    std::fs::write(&tmp, bytes)?;
    std::fs::rename(tmp, path)
}

pub fn read_json(path: &Path) -> Option<Value> {
    serde_json::from_slice(&std::fs::read(path).ok()?).ok()
}

fn unhex_vec(s: &str) -> Option<Vec<u8>> {
    (s.len().is_multiple_of(2) && s.is_ascii())
        .then(|| {
            (0..s.len() / 2)
                .map(|i| u8::from_str_radix(&s[i * 2..i * 2 + 2], 16).ok())
                .collect()
        })
        .flatten()
}

/// Writes `identity.json` 0600. Used on first run and when the host rotates its key.
pub fn save_identity(dir: &Path, host_id: &str, identity: &Identity) -> io::Result<()> {
    let path = dir.join("identity.json");
    let body = json!({"hostId": host_id, "cert": hex(identity.cert_der()), "key": hex(identity.key_der())});
    write_atomic(&path, body.to_string().as_bytes())?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))?;
    }
    Ok(())
}

/// Host id plus TLS identity. Kept in a 0600 file for now; the OS keystore replaces it with the vault step.
pub fn load_or_create_identity(dir: &Path) -> io::Result<(String, Identity)> {
    let path = dir.join("identity.json");
    if let Some(v) = read_json(&path) {
        let parts = (|| {
            let id = v["hostId"].as_str()?.to_string();
            Some((
                id,
                Identity::from_der(
                    unhex_vec(v["cert"].as_str()?)?,
                    unhex_vec(v["key"].as_str()?)?,
                ),
            ))
        })();
        if let Some(found) = parts {
            return Ok(found);
        }
    }
    let identity = Identity::generate().map_err(|e| io::Error::other(format!("{e:?}")))?;
    let host_id = hex(&rand::random::<[u8; 8]>());
    save_identity(dir, &host_id, &identity)?;
    Ok((host_id, identity))
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Device {
    pub id: String,
    pub fp: Fp,
    pub name: String,
}

pub fn load_devices(dir: &Path) -> Vec<Device> {
    let Some(Value::Array(list)) = read_json(&dir.join("devices.json")) else {
        return vec![];
    };
    list.iter()
        .filter_map(|d| {
            Some(Device {
                id: d["id"].as_str()?.into(),
                fp: unhex(d["fp"].as_str()?)?,
                name: d["name"].as_str()?.into(),
            })
        })
        // An older build appended a row per pairing; keep the newest row for each fingerprint.
        .fold(Vec::new(), |mut acc: Vec<Device>, d| {
            acc.retain(|x| x.fp != d.fp);
            acc.push(d);
            acc
        })
}

pub fn save_devices(dir: &Path, devices: &[Device]) -> io::Result<()> {
    let list: Vec<Value> = devices
        .iter()
        .map(|d| json!({"id": d.id, "fp": hex(&d.fp), "name": d.name}))
        .collect();
    write_atomic(
        &dir.join("devices.json"),
        Value::Array(list).to_string().as_bytes(),
    )
}
