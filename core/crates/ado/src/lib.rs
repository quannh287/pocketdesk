//! Azure DevOps client: WIQL, work item reads, JSON-patch writes, retry.
//!
//! Infrastructure, not a module: it never sees `App`, so an HTTP call can never be made while
//! the command bus holds its lock. Transport is injected through [`Http`] so tests reach none.

mod client;
mod http;

pub use client::{field, Call, CallSink, Client, Config, Detail, Item, Op, Revision, Secret};
pub use http::{Http, Request, Response, Transport};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Error {
    NotConfigured,
    /// Both 401 and 203: ADO answers a rejected PAT with 203 and an HTML sign-in page.
    Unauthorized,
    Http(u16, String),
    Network(String),
}

impl Error {
    /// Whether retrying the same request could succeed. Never true for `Unauthorized`:
    /// a revoked PAT stays revoked, and retrying only delays telling the person.
    pub fn transient(&self) -> bool {
        match self {
            Error::Network(_) => true,
            Error::Http(s, _) => *s == 429 || *s >= 500,
            _ => false,
        }
    }
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Error::NotConfigured => write!(f, "Azure DevOps is not configured"),
            Error::Unauthorized => write!(f, "Azure DevOps rejected the token"),
            Error::Http(s, body) => write!(f, "Azure DevOps answered {s}: {body}"),
            Error::Network(e) => write!(f, "Azure DevOps unreachable: {e}"),
        }
    }
}

impl std::error::Error for Error {}
