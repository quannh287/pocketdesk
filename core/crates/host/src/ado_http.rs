//! The one place that opens a socket to the internet.
//!
//! `ureq` over rustls, synchronous, run inside `spawn_blocking` by its only caller. Chosen over
//! `reqwest` because four endpoints and a handful of requests per sync do not pay for hyper,
//! h2 and tower — see the ADR. Cookies are not compiled in: a stored cookie would mask the next
//! 203 sign-in page ADO answers a dead PAT with.

use pocketdesk_ado::{Http, Request, Response, Transport};
use std::sync::Arc;
use std::time::Duration;

/// Long enough for a slow WIQL on a big project, short enough that a hung link still ends the
/// sync while the person is watching.
const TIMEOUT: Duration = Duration::from_secs(15);

pub struct UreqHttp(ureq::Agent);

impl UreqHttp {
    // ring has no post-quantum key exchange, which is why rustls deprecates this provider. The
    // alternative is aws-lc-rs: a second C/asm build, and a provider that can clash with the one
    // session installs. Taken knowingly — the PAT is rotatable, and this is the upgrade path.
    #[allow(deprecated)]
    pub fn shared() -> Arc<dyn Http> {
        let tls = ureq::tls::TlsConfig::builder()
            .provider(ureq::tls::TlsProvider::Rustls)
            // The first time this workspace verifies a certificate chain instead of pinning a
            // fingerprint, so the root store is a new trust surface, not a Cargo.toml line.
            .root_certs(ureq::tls::RootCerts::WebPki)
            // Session builds its rustls configs with ring and installs no process default, so
            // this one says ring too rather than inheriting whatever is installed later.
            .unversioned_rustls_crypto_provider(Arc::new(rustls::crypto::ring::default_provider()))
            .build();
        let cfg = ureq::Agent::config_builder()
            .timeout_global(Some(TIMEOUT))
            // ADO answers a rejected PAT with 203 and an HTML page; the status and the body are
            // both the answer, so a non-2xx is data here, not an error.
            .http_status_as_error(false)
            .tls_config(tls)
            .build();
        Arc::new(UreqHttp(cfg.new_agent()))
    }
}

impl Http for UreqHttp {
    fn send(&self, req: &Request, auth: &str) -> Result<Response, Transport> {
        let mut b = ureq::http::Request::builder()
            .method(req.method)
            .uri(&req.url)
            .header("Authorization", auth)
            .header("Accept", "application/json");
        if !req.content_type.is_empty() {
            b = b.header("Content-Type", req.content_type);
        }
        let built = b
            .body(req.body.clone().unwrap_or_default())
            .map_err(|e| Transport::Network(e.to_string()))?;
        let mut out = self.0.run(built).map_err(fault)?;
        let status = out.status().as_u16();
        let body = out
            .body_mut()
            .with_config()
            .limit(4 * 1024 * 1024)
            .read_to_vec()
            .map_err(fault)?;
        Ok(Response { status, body })
    }
}

/// Never includes the request: its URL is harmless, but keeping the shape narrow means a future
/// edit cannot widen it into something that carries the header.
fn fault(e: ureq::Error) -> Transport {
    match e {
        ureq::Error::Timeout(_) => Transport::Timeout,
        other => Transport::Network(other.to_string()),
    }
}
