//! Remote control for the host's sound player (ADR 0029). The host app plays; this module
//! forwards client commands to it and mirrors what it reports back.

use pocketdesk_app::{BoxFuture, Module, Tier};
use pocketdesk_protocol::AckError;
use serde_json::{json, Value};

/// Hands a validated client command to the host app.
pub type Forward = Box<dyn Fn(&str, &Value) + Send + Sync>;

pub struct SoundModule {
    rev: u64,
    state: Value,
    forward: Forward,
}

impl SoundModule {
    pub fn new(forward: Forward) -> Self {
        // `available: false` until a player reports, so clients hide the control on hosts without one.
        Self {
            rev: 0,
            state: json!({ "available": false }),
            forward,
        }
    }
}

fn valid(action: &str, args: &Value) -> bool {
    match action {
        "play" => args["preset"]
            .as_str()
            .is_some_and(|p| !p.is_empty() && p.len() <= 100),
        "setMaster" => args["level"]
            .as_f64()
            .is_some_and(|l| (0.0..=1.0).contains(&l)),
        "setTick" | "setHush" => args["on"].is_boolean(),
        "stop" | "shuffle" => true,
        _ => false,
    }
}

impl Module for SoundModule {
    fn name(&self) -> &str {
        "sound"
    }

    fn snapshot(&self) -> (u64, Value) {
        (self.rev, self.state.clone())
    }

    fn tier(&self, action: &str, _args: &Value) -> Option<Tier> {
        match action {
            "play" | "stop" | "shuffle" | "setMaster" | "setTick" | "setHush" => Some(Tier::Low),
            // Only the host's own player may say what is playing.
            "report" => Some(Tier::Top),
            _ => None,
        }
    }

    fn command<'a>(
        &'a mut self,
        action: &'a str,
        args: &'a Value,
    ) -> BoxFuture<'a, Result<(), AckError>> {
        Box::pin(async move {
            if action == "report" {
                let Some(obj) = args.as_object() else {
                    return Err(AckError::BadArgs);
                };
                let mut next = Value::Object(obj.clone());
                next["available"] = true.into();
                if next != self.state {
                    self.state = next;
                    self.rev += 1;
                }
                return Ok(());
            }
            if !valid(action, args) {
                return Err(AckError::BadArgs);
            }
            (self.forward)(action, args);
            Ok(())
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Mutex};

    fn module() -> (SoundModule, Arc<Mutex<Vec<String>>>) {
        let seen = Arc::new(Mutex::new(Vec::new()));
        let log = seen.clone();
        let m = SoundModule::new(Box::new(move |a, args| {
            log.lock().unwrap().push(format!("{a} {args}"))
        }));
        (m, seen)
    }

    #[tokio::test]
    async fn forwards_valid_commands_and_rejects_bad_args() {
        let (mut m, seen) = module();
        m.command("play", &json!({"preset": "Rainy Cabin"}))
            .await
            .unwrap();
        m.command("setMaster", &json!({"level": 0.4}))
            .await
            .unwrap();
        assert_eq!(
            m.command("setMaster", &json!({"level": 2})).await,
            Err(AckError::BadArgs)
        );
        assert_eq!(m.command("play", &json!({})).await, Err(AckError::BadArgs));
        assert_eq!(seen.lock().unwrap().len(), 2);
        assert_eq!(
            m.snapshot().0,
            0,
            "commands change nothing until the player reports"
        );
    }

    #[tokio::test]
    async fn report_moves_rev_only_on_change() {
        let (mut m, _) = module();
        assert_eq!(m.snapshot().1["available"], false);
        let r = json!({"playing": true, "preset": "Power Nap"});
        m.command("report", &r).await.unwrap();
        m.command("report", &r).await.unwrap();
        let (rev, state) = m.snapshot();
        assert_eq!(rev, 1);
        assert_eq!(state["available"], true);
        assert_eq!(state["preset"], "Power Nap");
        assert_eq!(m.tier("report", &r), Some(Tier::Top));
    }
}
