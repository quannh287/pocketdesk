//! `deskctl`: the agent's way into PocketDesk — an MCP server over stdio, plus the same
//! commands by hand. See docs/adr/0006-agent-control-surface.md.

use pocketdesk_mcp::{host_dir, serve_stdio, Agent};
use serde_json::{json, Value};
use std::io::{self, Write};
use std::path::{Path, PathBuf};

const USAGE: &str = "\
deskctl — PocketDesk agent surface

  deskctl mcp                       MCP server over stdio (what an agent runs)
  deskctl state [module]            print a module's state as JSON
  deskctl do <module> <action> [json]
  deskctl audit [limit]
  deskctl install [config]          add deskctl to an MCP config (default ~/.claude.json)
  deskctl uninstall [config]        remove only our entry again

Env: POCKETDESK_DIR overrides the host data dir.
";

fn main() -> std::process::ExitCode {
    match run() {
        Ok(()) => std::process::ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("deskctl: {e}");
            std::process::ExitCode::FAILURE
        }
    }
}

fn run() -> io::Result<()> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let arg = |i: usize| args.get(i).map(String::as_str);
    let agent = || Agent::open(&host_dir(), &label());
    match arg(0) {
        Some("mcp") => serve_stdio(&agent()?),
        Some("state") => show(agent()?.state(arg(1).unwrap_or("focus"))?),
        Some("audit") => show(agent()?.audit(arg(1).and_then(|n| n.parse().ok()).unwrap_or(20))?),
        Some("do") => {
            let (Some(module), Some(action)) = (arg(1), arg(2)) else {
                return Err(io::Error::other(
                    "usage: deskctl do <module> <action> [json]",
                ));
            };
            let cmd_args: Value = serde_json::from_str(arg(3).unwrap_or("{}"))
                .map_err(|e| io::Error::other(format!("tham số không phải JSON: {e}")))?;
            show(agent()?.command(module, action, cmd_args)?)
        }
        Some("install") => install(&config_path(arg(1))),
        Some("uninstall") => uninstall(&config_path(arg(1))),
        _ => {
            print!("{USAGE}");
            Ok(())
        }
    }
}

/// Which agent is calling, for the audit log; the host sanitizes it either way.
fn label() -> String {
    std::env::var("POCKETDESK_AGENT").unwrap_or_else(|_| "deskctl".into())
}

fn show(v: Value) -> io::Result<()> {
    let ok = v["ok"] == json!(true);
    let body = if ok { &v["result"] } else { &v["error"] };
    writeln!(io::stdout(), "{}", serde_json::to_string_pretty(body)?)?;
    if ok {
        Ok(())
    } else {
        Err(io::Error::other(format!(
            "PocketDesk từ chối: {}",
            v["error"]
        )))
    }
}

fn config_path(arg: Option<&str>) -> PathBuf {
    match arg {
        Some(p) => PathBuf::from(p),
        None => PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".claude.json"),
    }
}

/// Keeps every other server in the file: read, change one key, write back.
fn edit_config(path: &Path, change: impl FnOnce(&mut Value) -> bool) -> io::Result<()> {
    // A symlink usually means the file is managed (stow, home-manager); writing through it
    // would edit the real dotfile behind the owner's back.
    if std::fs::symlink_metadata(path).is_ok_and(|m| m.file_type().is_symlink()) {
        return Err(io::Error::other(format!(
            "{} là symlink; sửa file gốc rồi chạy lại",
            path.display()
        )));
    }
    let existing = std::fs::read(path).ok();
    let mut config: Value = match &existing {
        Some(bytes) => serde_json::from_slice(bytes)
            .map_err(|e| io::Error::other(format!("{} không phải JSON: {e}", path.display())))?,
        None => json!({}),
    };
    if !config.is_object() {
        return Err(io::Error::other(format!(
            "{} không phải object JSON",
            path.display()
        )));
    }
    if !change(&mut config) {
        println!("{}: không có gì để đổi", path.display());
        return Ok(());
    }
    // A config can hold other servers' tokens, so the backup is as closed as the file itself.
    if let Some(bytes) = &existing {
        let backup = path.with_extension("pocketdesk-backup");
        std::fs::write(&backup, bytes)?;
        lock_down(&backup)?;
    }
    let tmp = path.with_extension("pocketdesk-tmp");
    std::fs::write(&tmp, serde_json::to_vec_pretty(&config)?)?;
    lock_down(&tmp)?;
    std::fs::rename(&tmp, path)?;
    println!("{}: đã cập nhật", path.display());
    Ok(())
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

fn install(path: &Path) -> io::Result<()> {
    let exe = std::env::current_exe()?;
    edit_config(path, |config| {
        let servers = config
            .as_object_mut()
            .unwrap()
            .entry("mcpServers")
            .or_insert_with(|| json!({}));
        let entry = json!({"command": exe.to_string_lossy(), "args": ["mcp"]});
        if servers.get("pocketdesk") == Some(&entry) {
            return false;
        }
        servers["pocketdesk"] = entry;
        true
    })
}

fn uninstall(path: &Path) -> io::Result<()> {
    edit_config(path, |config| {
        config["mcpServers"]
            .as_object_mut()
            .is_some_and(|s| s.remove("pocketdesk").is_some())
    })
}
