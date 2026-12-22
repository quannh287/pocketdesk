use crate::Tier;
use pocketdesk_protocol::AckError;
use serde_json::Value;
use std::future::Future;
use std::pin::Pin;

pub type BoxFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

/// A feature (focus, vault, control). Reachable only through `App`.
pub trait Module: Send + Sync {
    fn name(&self) -> &str;
    /// `(rev, state)`; `rev` grows by one on every change.
    fn snapshot(&self) -> (u64, Value);
    /// Risk tier of an action; `None` means the action does not exist. `args` lets a wrapper
    /// action (`batch`) report the tier of what it carries.
    fn tier(&self, action: &str, args: &Value) -> Option<Tier>;
    /// State worth saving across restarts, if any. The host writes it to disk when `rev` moves.
    fn persisted(&self) -> Option<Value> {
        None
    }
    /// Time-driven changes (timer ended). Returns true if state changed; called at `next_tick` or after any change.
    fn tick(&mut self, _now_ms: i64) -> bool {
        false
    }
    /// Epoch ms when `tick` next has work; `None` lets the host sleep until a command arrives.
    fn next_tick(&self) -> Option<i64> {
        None
    }
    /// Read-only extras the host UI asks for by name (stats, pending exports). No protocol
    /// message reaches this, so it never goes on the wire and is not audited.
    fn query(&self, _name: &str, _args: &Value) -> Option<Value> {
        None
    }
    /// What an action is about to touch, for the approval dialog ("which tasks go?").
    fn describe(&self, _action: &str, _args: &Value) -> Option<String> {
        None
    }
    /// Ids the last command made, so a caller that cannot diff snapshots can use them next.
    fn created(&self) -> &[u64] {
        &[]
    }
    fn command<'a>(
        &'a mut self,
        action: &'a str,
        args: &'a Value,
    ) -> BoxFuture<'a, Result<(), AckError>>;
}
