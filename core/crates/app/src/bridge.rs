use crate::{App, Principal};
use pocketdesk_protocol::AckError;
use pocketdesk_session::HostApp;
use serde_json::Value;

impl HostApp for App {
    fn snapshot(&self, module: &str) -> Option<(u64, Value)> {
        // A paired device may read; per-device read grants can come with the grants UI.
        App::snapshot(self, module)
    }

    async fn command(
        &mut self,
        peer: &str,
        module: &str,
        action: &str,
        args: &Value,
    ) -> Result<(), AckError> {
        self.dispatch(&Principal::Device(peer.into()), module, action, args)
            .await
    }
}
