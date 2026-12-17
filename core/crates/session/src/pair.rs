//! One-time pairing: QR invite, HMAC proof, single-use token.

use crate::conn::Conn;
use crate::tls::Fp;
use crate::{now_ms, Error, HANDSHAKE};
use hmac::{Hmac, Mac};
use pocketdesk_protocol::Message;
use serde_json::{json, Value};
use sha2::Sha256;
use std::future::Future;
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::time::timeout;

pub const INVITE_TTL_MS: i64 = 2 * 60 * 1000;

pub type Token = [u8; 16];

pub fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

pub fn unhex<const N: usize>(s: &str) -> Option<[u8; N]> {
    if s.len() != N * 2 || !s.is_ascii() {
        return None;
    }
    let mut out = [0u8; N];
    for (i, o) in out.iter_mut().enumerate() {
        *o = u8::from_str_radix(&s[i * 2..i * 2 + 2], 16).ok()?;
    }
    Some(out)
}

fn mac(token: &Token, phone_fp: &Fp, host_fp: &Fp) -> Hmac<Sha256> {
    let mut m = Hmac::<Sha256>::new_from_slice(token).expect("any key length");
    m.update(phone_fp);
    m.update(host_fp);
    m
}

/// `proof = HMAC(token, phoneFp ‖ hostFp)`, hex.
pub fn proof(token: &Token, phone_fp: &Fp, host_fp: &Fp) -> String {
    hex(&mac(token, phone_fp, host_fp).finalize().into_bytes())
}

/// What the host puts in the QR code.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Invite {
    pub host_id: String,
    pub host_fp: Fp,
    pub token: Token,
    pub expires_at: i64,
}

impl Invite {
    pub fn new(host_id: impl Into<String>, host_fp: Fp) -> Self {
        Invite {
            host_id: host_id.into(),
            host_fp,
            token: rand::random(),
            expires_at: now_ms() + INVITE_TTL_MS,
        }
    }

    pub fn to_json(&self) -> String {
        json!({
            "hostId": self.host_id,
            "hostFp": hex(&self.host_fp),
            "token": hex(&self.token),
            "expiresAt": self.expires_at,
        })
        .to_string()
    }

    pub fn expired(&self, now: i64) -> bool {
        now > self.expires_at
    }

    /// How long until it expires, 0 once it has.
    pub fn remaining(&self, now: i64) -> Duration {
        Duration::from_millis(self.expires_at.saturating_sub(now).max(0) as u64)
    }

    pub fn from_json(s: &str) -> Option<Self> {
        let v: Value = serde_json::from_str(s).ok()?;
        Some(Invite {
            host_id: v["hostId"].as_str()?.into(),
            host_fp: unhex(v["hostFp"].as_str()?)?,
            token: unhex(v["token"].as_str()?)?,
            expires_at: v["expiresAt"].as_i64()?,
        })
    }
}

/// Wrong proofs an invite tolerates before it closes. The token is 128 random bits, so this is
/// not what stops a guess; it bounds the noise a LAN peer can make.
pub const MAX_TRIES: u32 = 5;

/// Host-side state of one open invite. A correct proof burns the token; a wrong one costs a try.
pub struct PendingInvite {
    invite: Invite,
    used: bool,
    tries: u32,
}

impl PendingInvite {
    pub fn new(invite: Invite) -> Self {
        PendingInvite {
            invite,
            used: false,
            tries: 0,
        }
    }

    pub fn invite(&self) -> &Invite {
        &self.invite
    }

    /// Whether this invite is finished: redeemed, declined, or out of tries.
    pub fn spent(&self) -> bool {
        self.used
    }

    pub fn redeem(&mut self, now: i64, phone_fp: &Fp, proof_hex: &str) -> Result<(), &'static str> {
        if self.used {
            return Err("invite already used");
        }
        if now > self.invite.expires_at {
            return Err("invite expired");
        }
        // mDNS is unauthenticated, so anyone on the LAN can advertise `pair=1` and be dialled
        // first. Burning the token on their wrong proof would let them kill every QR the person
        // opens, forever; the attempt budget closes the window without handing them that.
        self.tries += 1;
        self.used = self.tries >= MAX_TRIES;
        let ok = unhex::<32>(proof_hex).is_some_and(|given| {
            mac(&self.invite.token, phone_fp, &self.invite.host_fp)
                .verify_slice(&given)
                .is_ok()
        });
        if !ok {
            return Err("bad proof");
        }
        self.used = true;
        Ok(())
    }
}

/// How long the phone waits for `pairResult`: covers the user answering the host's confirmation.
pub const PAIR_RESULT_WAIT: Duration = Duration::from_secs(65);

pub const DECLINED: &str = "declined on the host";

/// Host side, after TLS: waits for `pair`, verifies, asks `approve`, answers `pairResult`.
/// `phone_fp` is the fingerprint TLS saw; on success the caller pins it.
pub async fn host_pair<T>(
    io: T,
    pending: &mut PendingInvite,
    phone_fp: &Fp,
    approve: impl Future<Output = bool>,
) -> Result<(), Error>
where
    T: AsyncRead + AsyncWrite + Send + 'static,
{
    let mut conn = Conn::new(io);
    let Message::Pair { proof } = timeout(HANDSHAKE, conn.recv())
        .await
        .map_err(|_| Error::Timeout)??
    else {
        return Err(Error::Handshake("expected pair"));
    };
    // Ask only after a valid proof, so a phone without this invite never reaches the user.
    let res = match pending.redeem(now_ms(), phone_fp, &proof) {
        Ok(()) if !approve.await => Err(DECLINED),
        r => r,
    };
    conn.send(&Message::PairResult { ok: res.is_ok() }).await?;
    res.map_err(Error::Pairing)
}

/// Phone side, after TLS: sends the proof and waits for the verdict.
pub async fn client_pair<T>(io: T, invite: &Invite, phone_fp: &Fp) -> Result<(), Error>
where
    T: AsyncRead + AsyncWrite + Send + 'static,
{
    let mut conn = Conn::new(io);
    conn.send(&Message::Pair {
        proof: proof(&invite.token, phone_fp, &invite.host_fp),
    })
    .await?;
    match timeout(PAIR_RESULT_WAIT, conn.recv())
        .await
        .map_err(|_| Error::Timeout)??
    {
        Message::PairResult { ok: true } => Ok(()),
        Message::PairResult { ok: false } => Err(Error::Pairing("host rejected the proof")),
        _ => Err(Error::Handshake("expected pairResult")),
    }
}
