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

/// Writes a file only this user can read. The temp file is created `0600` before the first byte
/// lands, so the secret is never world-readable, not even for the instant a write-then-chmod
/// leaves open — which is long enough for another process on this Mac to read it.
pub fn write_private(path: &Path, bytes: &[u8]) -> io::Result<()> {
    use std::io::Write;
    let tmp = path.with_extension("tmp");
    // A temp file left by a crashed run would make `create_new` fail; nothing else owns this name.
    let _ = std::fs::remove_file(&tmp);
    let mut o = std::fs::OpenOptions::new();
    o.write(true).create_new(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut o, 0o600);
    o.open(&tmp)?.write_all(bytes)?;
    std::fs::rename(tmp, path)
}

/// Reads a file written by `write_private`, refusing one anybody else could have read or planted.
/// `Ok(None)` means it is simply not there; an error means it is there and must not be trusted.
pub fn read_private(path: &Path) -> io::Result<Option<Vec<u8>>> {
    let f = match std::fs::File::open(path) {
        Ok(f) => f,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e),
    };
    #[cfg(unix)]
    {
        use std::os::unix::fs::{MetadataExt, PermissionsExt};
        let m = f.metadata()?;
        if m.permissions().mode() & 0o077 != 0 {
            return Err(io::Error::other(format!(
                "{} đọc được bởi người khác, hãy chạy: chmod 600 {}",
                path.display(),
                path.display()
            )));
        }
        // SAFETY: getuid cannot fail and touches no memory we own.
        if m.uid() != unsafe { libc::getuid() } {
            return Err(io::Error::other(format!(
                "{} không thuộc về người dùng này",
                path.display()
            )));
        }
    }
    let mut buf = Vec::new();
    std::io::Read::read_to_end(&mut { f }, &mut buf)?;
    Ok(Some(buf))
}

fn read_private_json(path: &Path) -> io::Result<Option<Value>> {
    Ok(read_private(path)?.and_then(|b| serde_json::from_slice(&b).ok()))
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

/// Where the host's own TLS identity lives.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeyStore {
    /// macOS login keychain, under this account name. What the shipped app uses.
    Keychain(&'static str),
    /// Inside `identity.json`, 0600. Tests and CI, which have no keychain to talk to.
    File,
}

/// The account the shipped app stores its identity under.
pub const ACCOUNT: &str = "host-identity-key";

/// The account the Azure DevOps personal access token is stored under.
pub const PAT_ACCOUNT: &str = "ado-pat";

/// The account the Jira API token is stored under (ADR 0024).
pub const JIRA_TOKEN_ACCOUNT: &str = "jira-token";

/// Reads a secret from the OS keystore. `KeyStore::File` has none, so a caller on that path
/// keeps its secret in its own `write_private` file instead.
pub fn read_secret(store: KeyStore, account: &str) -> Option<String> {
    match store {
        KeyStore::File => None,
        KeyStore::Keychain(_) => {
            String::from_utf8(keychain_entry(account).ok()?.get_secret().ok()?).ok()
        }
    }
}

/// Returns whether the keystore took it; `false` means the caller must store it itself.
pub fn write_secret(store: KeyStore, account: &str, secret: &str) -> io::Result<bool> {
    match store {
        KeyStore::File => Ok(false),
        KeyStore::Keychain(_) => {
            keychain_entry(account)?
                .set_secret(secret.as_bytes())
                .map_err(|e| io::Error::other(format!("không lưu được vào Keychain: {e}")))?;
            Ok(true)
        }
    }
}

pub fn delete_secret(store: KeyStore, account: &str) {
    if let KeyStore::Keychain(_) = store {
        if let Ok(e) = keychain_entry(account) {
            let _ = e.delete_credential();
        }
    }
}

#[cfg(target_os = "macos")]
fn keychain_entry(account: &str) -> io::Result<keyring_core::Entry> {
    const SERVICE: &str = "dev.pocketdesk.mac";
    let store: std::sync::Arc<keyring_core::api::CredentialStore> =
        apple_native_keyring_store::keychain::Store::new()
            .map_err(|e| io::Error::other(format!("không mở được Keychain: {e}")))?;
    keyring_core::Entry::new_in_store(&store, SERVICE, account)
        .map_err(|e| io::Error::other(format!("không mở được mục Keychain: {e}")))
}

#[cfg(not(target_os = "macos"))]
fn keychain_entry(_account: &str) -> io::Result<keyring_core::Entry> {
    Err(io::Error::other("Keychain chỉ có trên macOS"))
}

/// Certificate and key travel together: a cert in one place and a key in another can drift
/// apart (a restored backup, a deleted file) into a pair that only fails at the TLS handshake.
fn pack(identity: &Identity) -> Value {
    json!({"cert": hex(identity.cert_der()), "key": hex(identity.key_der())})
}

fn unpack(v: &Value) -> Option<Identity> {
    Some(Identity::from_der(
        unhex_vec(v["cert"].as_str()?)?,
        unhex_vec(v["key"].as_str()?)?,
    ))
}

/// Writes the identity. With `Keychain` the whole identity goes to the OS keystore and
/// `identity.json` keeps only the host id, so a copy of the file no longer impersonates this Mac.
pub fn save_identity(
    dir: &Path,
    host_id: &str,
    identity: &Identity,
    store: KeyStore,
) -> io::Result<()> {
    let mut body = json!({ "hostId": host_id });
    match store {
        KeyStore::File => {
            let packed = pack(identity);
            body["cert"] = packed["cert"].clone();
            body["key"] = packed["key"].clone();
        }
        KeyStore::Keychain(account) => keychain_entry(account)?
            .set_secret(pack(identity).to_string().as_bytes())
            .map_err(|e| io::Error::other(format!("không lưu được khoá vào Keychain: {e}")))?,
    }
    write_private(&dir.join("identity.json"), body.to_string().as_bytes())
}

fn read_identity(store: KeyStore, v: &Value) -> Option<Identity> {
    match store {
        KeyStore::File => unpack(v),
        KeyStore::Keychain(account) => {
            let raw = keychain_entry(account).ok()?.get_secret().ok()?;
            unpack(&serde_json::from_slice::<Value>(&raw).ok()?)
        }
    }
}

/// Host id plus TLS identity, creating one on first run. An identity still written in
/// `identity.json` by an older build is moved into `store` on the way through.
pub fn load_or_create_identity(dir: &Path, store: KeyStore) -> io::Result<(String, Identity)> {
    // A readable or planted identity is an error, not a reason to quietly mint a new one: that
    // would rotate the host key and silently unpair every phone.
    if let Some(v) = read_private_json(&dir.join("identity.json"))? {
        if let Some(id) = v["hostId"].as_str().map(str::to_string) {
            // The file is the fallback only while migrating; after that the keychain is the truth.
            if let Some(identity) = read_identity(store, &v).or_else(|| unpack(&v)) {
                if v.get("key").is_some() && !matches!(store, KeyStore::File) {
                    save_identity(dir, &id, &identity, store)?;
                }
                return Ok((id, identity));
            }
        }
    }
    let identity = Identity::generate().map_err(|e| io::Error::other(format!("{e:?}")))?;
    let host_id = hex(&rand::random::<[u8; 8]>());
    save_identity(dir, &host_id, &identity, store)?;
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
