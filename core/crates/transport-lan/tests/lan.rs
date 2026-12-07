use pocketdesk_transport_lan::*;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};

#[tokio::test]
async fn dial_reaches_a_bound_listener_over_real_tcp() {
    let (l, port) = bind(0).await.unwrap();
    assert_ne!(port, 0);
    let server = tokio::spawn(async move {
        let mut s = accept(&l).await.unwrap();
        let mut buf = [0u8; 4];
        s.read_exact(&mut buf).await.unwrap();
        s.write_all(&buf).await.unwrap();
    });
    let mut c = dial(([127, 0, 0, 1], port).into()).await.unwrap();
    c.write_all(b"ping").await.unwrap();
    let mut back = [0u8; 4];
    c.read_exact(&mut back).await.unwrap();
    assert_eq!(&back, b"ping");
    server.await.unwrap();
}

#[tokio::test]
async fn dial_to_a_closed_port_fails_fast() {
    let (l, port) = bind(0).await.unwrap();
    drop(l);
    assert!(dial(([127, 0, 0, 1], port).into()).await.is_err());
}

/// Needs working multicast on the machine, which sandboxes and some CI runners block:
/// `cargo test -p pocketdesk-transport-lan -- --ignored`
#[tokio::test]
#[ignore]
async fn a_browser_finds_an_advertised_phone() {
    let (_l, port) = bind(0).await.unwrap();
    let _ad = advertise("phone-test", 1, true, port).unwrap();
    let mut b = browse().unwrap();
    let found = tokio::time::timeout(Duration::from_secs(10), async {
        loop {
            if let Some(Found::Up(d)) = b.events.recv().await {
                if d.id == "phone-test" && d.addr.is_ipv4() {
                    return d;
                }
            }
        }
    })
    .await
    .expect("service not found within 10s");
    assert!(found.pair);
    assert_eq!((found.pv, found.addr.port()), (1, port));
}
