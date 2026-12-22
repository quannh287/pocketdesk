//! `deskctl`: the agent's way into PocketDesk — an MCP server over stdio, plus the same
//! commands by hand. See docs/adr/0006-agent-control-surface.md.

mod targets;

use pocketdesk_mcp::{host_dir, serve_stdio, Agent};
use serde_json::{json, Value};
use std::io::{self, Write};
use targets::{State, Target};

const USAGE: &str = "\
deskctl — PocketDesk agent surface

  deskctl mcp                       MCP server over stdio (what an agent runs)
  deskctl state [module]            print a module's state as JSON
  deskctl read <name> [json]        anything else, e.g. ado.pending, app.state
  deskctl do <module> <action> [json]
  deskctl audit [limit]
  deskctl status                    which agents on this Mac point here
  deskctl install [agent|path]      register with every agent found, or just one
  deskctl uninstall [agent|path]    remove only our entry again

Agents: claude, codex, antigravity, gemini, opencode; anything else takes a config path.
Env: POCKETDESK_DIR overrides the host data dir, POCKETDESK_AGENT the name in the audit log.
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
        Some("read") => {
            let what =
                arg(1).ok_or_else(|| io::Error::other("usage: deskctl read <name> [json]"))?;
            show(agent()?.read(what, json_arg(arg(2))?)?)
        }
        Some("do") => {
            let (Some(module), Some(action)) = (arg(1), arg(2)) else {
                return Err(io::Error::other(
                    "usage: deskctl do <module> <action> [json]",
                ));
            };
            show(agent()?.command(module, action, json_arg(arg(3))?)?)
        }
        Some("status") => status(),
        Some("install") => register(arg(1), true),
        Some("uninstall") => register(arg(1), false),
        _ => {
            print!("{USAGE}");
            Ok(())
        }
    }
}

fn json_arg(raw: Option<&str>) -> io::Result<Value> {
    serde_json::from_str(raw.unwrap_or("{}"))
        .map_err(|e| io::Error::other(format!("tham số không phải JSON: {e}")))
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

/// One line per agent: key, name, path, state. The app's Settings page reads this.
fn status() -> io::Result<()> {
    for t in targets::all() {
        println!(
            "{}\t{}\t{}\t{}",
            t.key,
            t.label,
            t.path.display(),
            t.state().word()
        );
    }
    Ok(())
}

/// No argument means every agent that already has a config here; a key or a path means that one.
fn register(which: Option<&str>, install: bool) -> io::Result<()> {
    let chosen: Vec<Target> = match which {
        None => targets::all()
            .into_iter()
            .filter(|t| t.state() != State::Missing)
            .collect(),
        Some(a) => vec![targets::find(a).unwrap_or_else(|| targets::from_path(a))],
    };
    if chosen.is_empty() {
        println!(
            "Không thấy config của agent nào; truyền đường dẫn nếu agent của bạn để chỗ khác."
        );
        return Ok(());
    }
    let exe = std::env::current_exe()?;
    for t in chosen {
        let changed = if install {
            t.install(&exe)
        } else {
            t.uninstall()
        };
        match changed {
            Ok(true) => println!("{}: đã cập nhật ({})", t.label, t.path.display()),
            Ok(false) => println!("{}: không có gì để đổi", t.label),
            Err(e) => eprintln!("{}: {e}", t.label),
        }
    }
    Ok(())
}
