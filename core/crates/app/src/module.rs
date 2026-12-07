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
    /// Risk tier of an action; `None` means the action does not exist.
    fn tier(&self, action: &str) -> Option<Tier>;
    fn command<'a>(&'a mut self, action: &'a str, args: &'a Value) -> BoxFuture<'a, Result<(), AckError>>;
}
