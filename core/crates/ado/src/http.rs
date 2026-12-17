//! The injected transport seam. Synchronous on purpose: the whole client runs inside one
//! `spawn_blocking`, which keeps the fake in tests a plain struct instead of an async trait.

/// The `Authorization` header is not here: it is built per call and handed to [`Http::send`],
/// so a request can be logged or stored without carrying the PAT.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Request {
    pub method: &'static str,
    pub url: String,
    pub body: Option<Vec<u8>>,
    pub content_type: &'static str,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Response {
    pub status: u16,
    pub body: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Transport {
    Timeout,
    Network(String),
}

pub trait Http: Send + Sync {
    /// `auth` is the whole `Authorization` header value; implementations must not log it.
    fn send(&self, req: &Request, auth: &str) -> Result<Response, Transport>;
}
