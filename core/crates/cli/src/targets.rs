//! Where the agents on this Mac keep their MCP server list, and how to add or remove one entry
//! without touching anything else in the file.

use serde_json::{json, Value};
use std::io;
use std::path::{Path, PathBuf};

pub const NAME: &str = "pocketdesk";

/// How a config file spells "an MCP server I start myself".
#[derive(Clone, Copy, PartialEq)]
pub enum Kind {
    /// `mcpServers.<name> = {command, args}` — Claude Code, Antigravity, Gemini CLI.
    McpServers,
    /// `mcp.<name> = {type: "local", command: [exe, "mcp"], enabled: true}`.
    OpenCode,
    /// `[mcp_servers.<name>] command = "…", args = ["mcp"]`.
    Codex,
}

pub struct Target {
    pub key: &'static str,
    pub label: &'static str,
    pub path: PathBuf,
    pub kind: Kind,
}

fn home() -> PathBuf {
    PathBuf::from(std::env::var_os("HOME").unwrap_or_default())
}

/// Every agent we know the config shape of. Anything else takes a path on the command line.
pub fn all() -> Vec<Target> {
    let h = home();
    let t = |key, label, path, kind| Target {
        key,
        label,
        path,
        kind,
    };
    vec![
        t(
            "claude",
            "Claude Code",
            h.join(".claude.json"),
            Kind::McpServers,
        ),
        t("codex", "Codex", h.join(".codex/config.toml"), Kind::Codex),
        t(
            "antigravity",
            "Antigravity",
            h.join(".gemini/antigravity/mcp_config.json"),
            Kind::McpServers,
        ),
        t(
            "gemini",
            "Gemini CLI",
            h.join(".gemini/settings.json"),
            Kind::McpServers,
        ),
        t(
            "opencode",
            "OpenCode",
            h.join(".config/opencode/opencode.json"),
            Kind::OpenCode,
        ),
    ]
}

/// A bare path on the command line: the file itself says which shape it uses, since writing
/// `mcpServers` into an OpenCode config would leave an entry nothing ever reads.
pub fn from_path(path: &str) -> Target {
    let p = PathBuf::from(path);
    let text = std::fs::read_to_string(&p).unwrap_or_default();
    let kind = if p.extension().is_some_and(|e| e == "toml") {
        Kind::Codex
    } else if serde_json::from_str::<Value>(&text)
        .is_ok_and(|v| v.get("mcp").is_some() && v.get("mcpServers").is_none())
    {
        Kind::OpenCode
    } else {
        Kind::McpServers
    };
    Target {
        key: "config",
        label: "config",
        path: p,
        kind,
    }
}

pub fn find(key: &str) -> Option<Target> {
    all().into_iter().find(|t| t.key == key)
}

#[derive(PartialEq)]
pub enum State {
    /// The agent is not on this Mac, or has never written a config.
    Missing,
    Absent,
    Installed,
}

impl State {
    pub fn word(&self) -> &'static str {
        match self {
            State::Missing => "missing",
            State::Absent => "absent",
            State::Installed => "installed",
        }
    }
}

impl Target {
    pub fn state(&self) -> State {
        let Ok(text) = std::fs::read_to_string(&self.path) else {
            return State::Missing;
        };
        let found = match self.kind {
            Kind::Codex => text
                .parse::<toml_edit::DocumentMut>()
                .is_ok_and(|d| d.get("mcp_servers").and_then(|s| s.get(NAME)).is_some()),
            Kind::McpServers => json_has(&text, "mcpServers"),
            Kind::OpenCode => json_has(&text, "mcp"),
        };
        if found {
            State::Installed
        } else {
            State::Absent
        }
    }

    pub fn install(&self, exe: &Path) -> io::Result<bool> {
        self.edit(|text| match self.kind {
            Kind::Codex => codex_edit(text, Some(exe)),
            Kind::McpServers => json_edit(text, "mcpServers", || {
                json!({"command": exe.to_string_lossy(), "args": ["mcp"]})
            }),
            Kind::OpenCode => json_edit(text, "mcp", || {
                json!({"type": "local", "command": [exe.to_string_lossy(), "mcp"], "enabled": true})
            }),
        })
    }

    pub fn uninstall(&self) -> io::Result<bool> {
        self.edit(|text| match self.kind {
            Kind::Codex => codex_edit(text, None),
            Kind::McpServers => json_remove(text, "mcpServers"),
            Kind::OpenCode => json_remove(text, "mcp"),
        })
    }

    /// Reads, lets `change` rewrite the text, and writes it back atomically. Returns false when
    /// the file already said what we wanted.
    fn edit(&self, change: impl FnOnce(&str) -> io::Result<Option<String>>) -> io::Result<bool> {
        let path = &self.path;
        // A symlink usually means the file is managed (stow, home-manager); writing through it
        // would edit the real dotfile behind the owner's back.
        if std::fs::symlink_metadata(path).is_ok_and(|m| m.file_type().is_symlink()) {
            return Err(io::Error::other(format!(
                "{} là symlink; sửa file gốc rồi chạy lại",
                path.display()
            )));
        }
        let existing = std::fs::read_to_string(path).ok();
        let Some(next) = change(existing.as_deref().unwrap_or(""))? else {
            return Ok(false);
        };
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir)?;
        }
        // A config can hold other servers' API keys, so the backup is as closed as the file itself.
        if let Some(text) = &existing {
            let backup = path.with_extension("pocketdesk-backup");
            std::fs::write(&backup, text)?;
            lock_down(&backup)?;
        }
        let tmp = path.with_extension("pocketdesk-tmp");
        std::fs::write(&tmp, next)?;
        lock_down(&tmp)?;
        std::fs::rename(&tmp, path)?;
        Ok(true)
    }
}

fn parse_json(text: &str) -> io::Result<Value> {
    if text.trim().is_empty() {
        return Ok(json!({}));
    }
    let v: Value = serde_json::from_str(text)
        .map_err(|e| io::Error::other(format!("không phải JSON: {e}")))?;
    if !v.is_object() {
        return Err(io::Error::other("không phải object JSON"));
    }
    Ok(v)
}

fn json_has(text: &str, section: &str) -> bool {
    parse_json(text).is_ok_and(|v| v[section][NAME].is_object())
}

fn json_edit(
    text: &str,
    section: &str,
    entry: impl FnOnce() -> Value,
) -> io::Result<Option<String>> {
    let mut config = parse_json(text)?;
    let entry = entry();
    let servers = config
        .as_object_mut()
        .expect("checked above")
        .entry(section)
        .or_insert_with(|| json!({}));
    if servers.get(NAME) == Some(&entry) {
        return Ok(None);
    }
    servers[NAME] = entry;
    Ok(Some(serde_json::to_string_pretty(&config)?))
}

fn json_remove(text: &str, section: &str) -> io::Result<Option<String>> {
    let mut config = parse_json(text)?;
    let gone = config[section]
        .as_object_mut()
        .is_some_and(|s| s.remove(NAME).is_some());
    Ok(gone
        .then(|| serde_json::to_string_pretty(&config))
        .transpose()?)
}

/// `toml_edit` keeps the rest of the file byte for byte: Codex configs are hand-written.
fn codex_edit(text: &str, exe: Option<&Path>) -> io::Result<Option<String>> {
    let mut doc = text
        .parse::<toml_edit::DocumentMut>()
        .map_err(|e| io::Error::other(format!("không phải TOML: {e}")))?;
    let Some(exe) = exe else {
        let gone = doc
            .get_mut("mcp_servers")
            .and_then(|s| s.as_table_like_mut())
            .is_some_and(|s| s.remove(NAME).is_some());
        return Ok(gone.then(|| doc.to_string()));
    };
    let mut entry = toml_edit::Table::new();
    entry["command"] = toml_edit::value(exe.to_string_lossy().into_owned());
    let mut args = toml_edit::Array::new();
    args.push("mcp");
    entry["args"] = toml_edit::value(args);
    let servers = doc["mcp_servers"].or_insert(toml_edit::Item::Table({
        let mut t = toml_edit::Table::new();
        t.set_implicit(true);
        t
    }));
    let next = toml_edit::Item::Table(entry);
    if servers.get(NAME).map(|v| v.to_string()) == Some(next.to_string()) {
        return Ok(None);
    }
    servers[NAME] = next;
    Ok(Some(doc.to_string()))
}

#[cfg(unix)]
fn lock_down(path: &Path) -> io::Result<()> {
    use std::os::unix::fs::PermissionsExt;
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))
}

#[cfg(not(unix))]
fn lock_down(_path: &Path) -> io::Result<()> {
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn exe() -> PathBuf {
        PathBuf::from("/opt/deskctl")
    }

    #[test]
    fn json_keeps_other_servers_and_removes_only_ours() {
        let before = r#"{"mcpServers": {"other": {"command": "x"}}, "theme": "dark"}"#;
        let after = json_edit(before, "mcpServers", || json!({"command": "/opt/deskctl"}))
            .unwrap()
            .unwrap();
        assert!(json_has(&after, "mcpServers"));
        assert!(after.contains("other"), "{after}");
        // Running install twice must not rewrite the file.
        assert!(
            json_edit(&after, "mcpServers", || json!({"command": "/opt/deskctl"}))
                .unwrap()
                .is_none()
        );
        let gone = json_remove(&after, "mcpServers").unwrap().unwrap();
        assert!(!json_has(&gone, "mcpServers"));
        assert!(gone.contains("other") && gone.contains("dark"));
        assert!(json_remove(&gone, "mcpServers").unwrap().is_none());
    }

    #[test]
    fn codex_toml_round_trips_byte_for_byte() {
        let before =
            "model = \"gpt\"\n\n[mcp_servers.other]\ncommand = \"x\"\nargs = [\"serve\"]\n";
        let after = codex_edit(before, Some(&exe())).unwrap().unwrap();
        assert!(after.contains("[mcp_servers.pocketdesk]"), "{after}");
        assert!(codex_edit(&after, Some(&exe())).unwrap().is_none());
        let gone = codex_edit(&after, None).unwrap().unwrap();
        assert_eq!(gone, before);
        assert!(codex_edit(&gone, None).unwrap().is_none());
    }

    #[test]
    fn opencode_entry_is_a_local_command_list() {
        let out = json_edit(
            "{}",
            "mcp",
            || json!({"type": "local", "command": ["/opt/deskctl", "mcp"], "enabled": true}),
        )
        .unwrap()
        .unwrap();
        let v: Value = serde_json::from_str(&out).unwrap();
        assert_eq!(v["mcp"][NAME]["command"][1], "mcp");
        assert_eq!(v["mcp"][NAME]["enabled"], true);
    }
}
