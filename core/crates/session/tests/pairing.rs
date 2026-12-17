use pocketdesk_session::pair::*;
use pocketdesk_session::tls::*;
use pocketdesk_session::Error;
use tokio::io::duplex;

/// Phone listens, host dials; returns both TLS streams and fingerprints seen.
async fn tls_pair(
    host: &Identity,
    phone: &Identity,
    host_trusts: Trust,
    phone_trusts: Trust,
) -> (
    Result<(tokio_rustls::TlsStream<tokio::io::DuplexStream>, Fp), Error>,
    Result<(tokio_rustls::TlsStream<tokio::io::DuplexStream>, Fp), Error>,
) {
    let (a, b) = duplex(16384);
    tokio::join!(
        connect(a, host, host_trusts),
        accept(b, phone, phone_trusts)
    )
}

#[tokio::test]
async fn mutual_tls_pins_both_sides() {
    let (h, p) = (Identity::generate().unwrap(), Identity::generate().unwrap());
    let (hs, ps) = tls_pair(&h, &p, Trust::Only(vec![p.fp()]), Trust::Only(vec![h.fp()])).await;
    assert_eq!(hs.unwrap().1, p.fp());
    assert_eq!(ps.unwrap().1, h.fp());
}

#[tokio::test]
async fn unpinned_peer_is_rejected() {
    let (h, p, other) = (
        Identity::generate().unwrap(),
        Identity::generate().unwrap(),
        Identity::generate().unwrap(),
    );
    let (hs, ps) = tls_pair(&h, &p, Trust::Only(vec![other.fp()]), Trust::Any).await;
    assert!(hs.is_err() && ps.is_err());
    // TLS 1.3: the dialer finishes before the listener checks its certificate; only the listener must fail.
    let (_, ps) = tls_pair(&h, &p, Trust::Any, Trust::Only(vec![other.fp()])).await;
    assert!(ps.is_err());
}

/// Full path: TLS over duplex, then the pairing exchange. `tamper` flips the token the phone scanned.
async fn run_pairing(tamper: bool, approve: bool) -> (Result<(), Error>, Result<(), Error>, bool) {
    let (host, phone) = (Identity::generate().unwrap(), Identity::generate().unwrap());
    let invite = Invite::new("h1", host.fp());
    let mut scanned = invite.clone();
    if tamper {
        scanned.token[0] ^= 1;
    }
    let mut pending = PendingInvite::new(invite);
    let (hs, ps) = tls_pair(&host, &phone, Trust::Any, Trust::Only(vec![host.fp()])).await;
    let ((hstream, phone_fp), (pstream, _)) = (hs.unwrap(), ps.unwrap());
    let own_fp = phone.fp();
    let asked = std::sync::atomic::AtomicBool::new(false);
    let ask = async {
        asked.store(true, std::sync::atomic::Ordering::Relaxed);
        approve
    };
    let (h, c) = tokio::join!(
        host_pair(hstream, &mut pending, &phone_fp, ask),
        client_pair(pstream, &scanned, &own_fp)
    );
    (h, c, asked.into_inner())
}

#[tokio::test]
async fn pairing_succeeds_with_the_qr_token() {
    let (h, c, asked) = run_pairing(false, true).await;
    assert!(h.is_ok() && c.is_ok() && asked);
}

#[tokio::test]
async fn pairing_fails_with_a_wrong_token() {
    let (h, c, asked) = run_pairing(true, true).await;
    assert!(matches!(h, Err(Error::Pairing("bad proof"))) && c.is_err());
    assert!(
        !asked,
        "a phone without the invite must never reach the user"
    );
}

#[tokio::test]
async fn declining_on_the_host_fails_both_sides() {
    let (h, c, _) = run_pairing(false, false).await;
    assert!(matches!(h, Err(Error::Pairing(DECLINED))) && c.is_err());
}

#[test]
fn wrong_token_expired_and_reused_are_rejected() {
    let (phone, host) = ([1u8; 32], [2u8; 32]);
    let mk = || {
        PendingInvite::new(Invite {
            host_id: "h".into(),
            host_fp: host,
            token: [7; 16],
            expires_at: 1_000,
        })
    };
    let good = proof(&[7; 16], &phone, &host);

    assert!(mk().redeem(500, &phone, &good).is_ok());
    assert_eq!(
        mk().redeem(500, &phone, &proof(&[8; 16], &phone, &host)),
        Err("bad proof")
    );
    assert_eq!(mk().redeem(500, &[9; 32], &good), Err("bad proof"));
    assert_eq!(mk().redeem(1_001, &phone, &good), Err("invite expired"));

    // A malformed proof costs a try, not the invite; the phone that scanned the QR still gets in.
    let mut p = mk();
    assert_eq!(p.redeem(500, &phone, "zz"), Err("bad proof"));
    assert_eq!(p.redeem(500, &phone, &good), Ok(()));
}

#[test]
fn invite_json_round_trips() {
    let inv = Invite::new("h1", [5; 32]);
    assert_eq!(Invite::from_json(&inv.to_json()), Some(inv));
    assert_eq!(Invite::from_json("{}"), None);
}

/// A LAN peer that answers the dial first must not be able to kill the invite, or it can burn
/// every QR the person opens and pairing never works again.
#[test]
fn a_wrong_proof_spends_a_try_not_the_invite() {
    let (host, phone, bad) = (
        Identity::generate().unwrap(),
        Identity::generate().unwrap(),
        Identity::generate().unwrap(),
    );
    let invite = Invite::new("h", host.fp());
    let mut pending = PendingInvite::new(invite.clone());
    let now = invite.expires_at - 1;

    assert_eq!(
        pending.redeem(now, &bad.fp(), &"00".repeat(32)),
        Err("bad proof")
    );
    assert!(
        !pending.spent(),
        "one wrong proof must not close the invite"
    );

    // The phone that actually scanned the QR still gets in.
    let good = proof(&invite.token, &phone.fp(), &invite.host_fp);
    assert_eq!(pending.redeem(now, &phone.fp(), &good), Ok(()));
    assert!(pending.spent(), "a correct proof burns the token");
    assert_eq!(
        pending.redeem(now, &phone.fp(), &good),
        Err("invite already used"),
        "replaying it is refused"
    );
}

#[test]
fn an_invite_closes_once_the_tries_run_out() {
    let (host, bad) = (Identity::generate().unwrap(), Identity::generate().unwrap());
    let invite = Invite::new("h", host.fp());
    let mut pending = PendingInvite::new(invite.clone());
    let now = invite.expires_at - 1;
    for _ in 0..MAX_TRIES {
        assert_eq!(
            pending.redeem(now, &bad.fp(), &"00".repeat(32)),
            Err("bad proof")
        );
    }
    assert!(pending.spent());
    assert_eq!(
        pending.redeem(now, &bad.fp(), &"00".repeat(32)),
        Err("invite already used")
    );
}

#[test]
fn an_expired_invite_is_refused_without_spending_a_try() {
    let host = Identity::generate().unwrap();
    let invite = Invite::new("h", host.fp());
    let mut pending = PendingInvite::new(invite.clone());
    assert_eq!(
        pending.redeem(invite.expires_at + 1, &host.fp(), &"00".repeat(32)),
        Err("invite expired")
    );
}
