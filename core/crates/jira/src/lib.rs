//! Jira Cloud client: JQL search, comments, the Mappings catalog. No I/O of its own; transport is `pocketdesk_ado`'s
//! `Http` seam (ADR 0024 — one more Basic-auth JSON connection, not a second trait to inject).

mod adf;
mod client;

pub use adf::escape as escape_html;
pub use client::{Client, Comment, Config, Issue, Secret};
pub use pocketdesk_ado::{Call, CallSink, Http, Request, Response, Transport};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Error {
    NotConfigured,
    Unauthorized,
    Http(u16, String),
    Network(String),
}

impl Error {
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
            Error::NotConfigured => write!(f, "Jira is not configured"),
            Error::Unauthorized => write!(f, "Jira rejected the token"),
            Error::Http(s, body) => write!(f, "Jira answered {s}: {body}"),
            Error::Network(e) => write!(f, "Jira unreachable: {e}"),
        }
    }
}

impl std::error::Error for Error {}
