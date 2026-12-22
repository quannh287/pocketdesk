//! MCP server over stdio for agents, and the client for the host's agent socket.
//! See docs/adr/0006-agent-control-surface.md. Tool descriptions are fixed text: nothing a
//! task, a note or an agent wrote ever becomes an instruction to the model.

use serde_json::{json, Value};
use std::io::{self, BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};

pub const PROTOCOL: &str = "2024-11-05";

/// Where the Mac host keeps its data; `POCKETDESK_DIR` overrides it for tests and dev runs.
pub fn host_dir() -> PathBuf {
    if let Some(d) = std::env::var_os("POCKETDESK_DIR") {
        return PathBuf::from(d);
    }
    let home = PathBuf::from(std::env::var_os("HOME").unwrap_or_default());
    if cfg!(target_os = "macos") {
        home.join("Library/Application Support/PocketDesk")
    } else {
        home.join(".local/share/pocketdesk")
    }
}

pub struct Agent {
    sock: PathBuf,
    token: String,
    label: String,
}

impl Agent {
    /// Reading the token is the authentication: the file is 0600, so only this user can.
    pub fn open(dir: &Path, label: &str) -> io::Result<Agent> {
        let token = std::fs::read_to_string(dir.join("agent-token"))?
            .trim()
            .to_string();
        Ok(Agent {
            sock: dir.join("agent.sock"),
            token,
            label: label.to_string(),
        })
    }

    /// One request, one reply; a fresh connection each time keeps the host free of idle sockets.
    pub fn call(&self, mut req: Value) -> io::Result<Value> {
        req["token"] = json!(self.token);
        req["agent"] = json!(self.label);
        let stream = UnixStream::connect(&self.sock).map_err(|e| {
            io::Error::new(
                e.kind(),
                format!("không nối được PocketDesk ({}): {e}", self.sock.display()),
            )
        })?;
        let mut write = &stream;
        writeln!(write, "{req}")?;
        write.flush()?;
        let mut line = String::new();
        BufReader::new(&stream).read_line(&mut line)?;
        serde_json::from_str(&line).map_err(io::Error::other)
    }

    pub fn state(&self, module: &str) -> io::Result<Value> {
        self.call(json!({"op": "state", "module": module}))
    }

    pub fn command(&self, module: &str, action: &str, args: Value) -> io::Result<Value> {
        self.call(json!({"op": "cmd", "module": module, "action": action, "args": args}))
    }

    pub fn audit(&self, limit: u64) -> io::Result<Value> {
        self.call(json!({"op": "audit", "limit": limit}))
    }
}

fn tools() -> Value {
    json!([
        {
            "name": "focus_state",
            "description": "Read the Focus state on this Mac: the task list, the selected task, and the running timer with its phase and end time.",
            "inputSchema": {"type": "object", "properties": {}},
        },
        {
            "name": "focus_command",
            "description": "Run one Focus command. Arguments per action, all ids are the numeric `id` from focus_state:\n\
    - addTask {title, parentId?, priority? 1-4, notes?, estimate? hours, plannedOn? \"yyyy-MM-dd\", area?}\n\
    - editTask {taskId, title?, parentId?, priority?, notes?, estimate?, plannedOn?, area?, state?}\n\
    - completeTask {taskId, on: true|false}\n\
    - deleteTask {taskId}\n\
    - selectTask {taskId} · toggleSelected {taskId} · toggleGroup {groupId} · taskDone {taskId}\n\
    - selectMode {mode: \"pomodoro\"|\"timer\"} · startFocus {} · stopFocus {} · pause {} · resume {}\n\
    - addArea {name, place: \"office\"|\"home\", match?, habit?} · editArea {areaId, name?, place?, match?, habit?, paused?} · setOfficeHours {days, from \"HH:mm\", to \"HH:mm\"}\n\
    - startHabit {areaId, day \"yyyy-MM-dd\"} · logHabit {areaId, day, add?, done?, skip?}\n\
    - batch {ops: [{action, args}]} runs up to 50 addTask, editTask, completeTask and deleteTask in one go: all of them apply or none does, and the board moves once. Use it to plan a week, clear a column, or delete several tasks with one question instead of one per task.\n\
    `state` is free text mirroring whatever the source system calls it (\"In Progress\", \"Committed\"); completeTask is the shortcut for Done and New. `plannedOn` is the day the task sits on the week board, a calendar date such as \"2026-12-11\"; `null` takes it off the week and back to the unplanned column. `priority` is only a priority, 1 the highest. A day holds the sum of its tasks' `estimate` in hours, taken from the children when a task has any.\n\
    `taskAreas` maps a task id to the area it counts under. On a task, `area` is the person's own choice: an area id, 0 for none on purpose, `null` for automatic. A child without a day follows its parent's. A habit is {days: [1-7, Monday is 1], unit: \"time\"|\"count\", target, noun?}, with minutes as the target for \"time\".\n\
    Add `rev` from focus_state to a task command to be refused when the task changed meanwhile. Commands need an agent lease, which the person at the Mac grants; a delete asks them once more per command, unless they switched that off in Settings.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "action": {"type": "string", "description": "Command name, for example completeTask."},
                    "args": {"type": "object", "description": "Arguments for that action, for example {\"taskId\": 5, \"on\": true}."},
                },
                "required": ["action", "args"],
            },
        },
        {
            "name": "audit_tail",
            "description": "Read the newest entries of the PocketDesk audit log: who ran what, and whether it was allowed.",
            "inputSchema": {
                "type": "object",
                "properties": {"limit": {"type": "integer", "description": "How many entries, newest first (default 20)."}},
            },
        },
    ])
}

fn text(v: &Value) -> Value {
    json!({"content": [{"type": "text", "text": v.to_string()}]})
}

fn failed(msg: String) -> Value {
    json!({"content": [{"type": "text", "text": msg}], "isError": true})
}

fn call_tool(agent: &Agent, params: &Value) -> Value {
    let args = &params["arguments"];
    let reply = match params["name"].as_str().unwrap_or_default() {
        "focus_state" => agent.state("focus"),
        "focus_command" => agent.command(
            "focus",
            args["action"].as_str().unwrap_or_default(),
            args.get("args").cloned().unwrap_or_else(|| json!({})),
        ),
        "audit_tail" => agent.audit(args["limit"].as_u64().unwrap_or(20)),
        other => return failed(format!("unknown tool: {other}")),
    };
    match reply {
        Err(e) => failed(e.to_string()),
        Ok(r) if r["ok"] == json!(true) => text(&r["result"]),
        // `Denied` means no lease yet; `BadArgs` means the action exists but the keys are wrong,
        // which costs an agent a round of guessing unless the reply says where to look.
        Ok(r) if r["error"] == json!("BadArgs") => failed(
            "BadArgs: sai tên tham số. Xem phần liệt kê theo từng action trong mô tả của focus_command (ví dụ completeTask cần {taskId, on}).".into(),
        ),
        Ok(r) => failed(format!("PocketDesk từ chối: {}", r["error"])),
    }
}

/// Serves MCP on stdin/stdout until the agent closes it.
pub fn serve_stdio(agent: &Agent) -> io::Result<()> {
    serve(agent, io::stdin().lock(), io::stdout())
}

pub fn serve(agent: &Agent, input: impl BufRead, mut out: impl Write) -> io::Result<()> {
    for line in input.lines() {
        let line = line?;
        if line.trim().is_empty() {
            continue;
        }
        let req: Value = match serde_json::from_str(&line) {
            Ok(v) => v,
            Err(e) => {
                writeln!(
                    out,
                    "{}",
                    json!({"jsonrpc": "2.0", "id": Value::Null, "error": {"code": -32700, "message": e.to_string()}})
                )?;
                out.flush()?;
                continue;
            }
        };
        // No id means a notification (`notifications/initialized`): do not answer it.
        let Some(id) = req.get("id").filter(|i| !i.is_null()).cloned() else {
            continue;
        };
        let result = match req["method"].as_str().unwrap_or_default() {
            "initialize" => Some(json!({
                "protocolVersion": PROTOCOL,
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "pocketdesk", "version": env!("CARGO_PKG_VERSION")},
            })),
            "tools/list" => Some(json!({"tools": tools()})),
            "tools/call" => Some(call_tool(agent, &req["params"])),
            "ping" => Some(json!({})),
            _ => None,
        };
        let reply = match result {
            Some(r) => json!({"jsonrpc": "2.0", "id": id, "result": r}),
            None => {
                json!({"jsonrpc": "2.0", "id": id, "error": {"code": -32601, "message": "method not found"}})
            }
        };
        writeln!(out, "{reply}")?;
        out.flush()?;
    }
    Ok(())
}
