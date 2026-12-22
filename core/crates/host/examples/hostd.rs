//! Runs the host engine in a terminal: prints a pairing QR with `--pair`, then logs events.
//! `cargo run -p pocketdesk-host --example hostd -- [--dir DIR] [--pair] [--no-usb] [--kindle]`
//! `--kindle` adds a Kindle panel and writes its setup file to `DIR/pocketdesk.json`.

use pocketdesk_host::{HostConfig, HostEngine};
use qrcode::{render::unicode, QrCode};

#[tokio::main]
async fn main() -> std::io::Result<()> {
    let args: Vec<String> = std::env::args().collect();
    let dir = args
        .iter()
        .position(|a| a == "--dir")
        .and_then(|i| args.get(i + 1))
        .cloned()
        .unwrap_or_else(|| "pocketdesk-data".into());
    let (engine, mut events) = HostEngine::start(HostConfig {
        keys: pocketdesk_host::KeyStore::File,
        dir: dir.into(),
        interactive: false,
        android_usb_port: (!args.iter().any(|a| a == "--no-usb")).then_some(47870),
        panel_port: Some(pocketdesk_host::panel::DEFAULT_PORT),
        ado_http: None,
        icloud: None,
    })
    .await?;
    println!(
        "host {} · data in {}",
        engine.host_id(),
        engine.dir().display()
    );
    for d in engine.devices() {
        println!("paired device: {} ({})", d.name, d.id);
    }
    if args.iter().any(|a| a == "--kindle") {
        let setup = engine.add_panel("Kindle", None).await?;
        let path = engine.dir().join("pocketdesk.json");
        std::fs::write(&path, setup)?;
        println!(
            "Kindle setup file: {} (copy it to the Kindle root)",
            path.display()
        );
    }
    if args.iter().any(|a| a == "--pair") {
        let json = engine.create_invite().to_json();
        let qr = QrCode::new(json.as_bytes()).expect("invite fits a QR code");
        println!(
            "{}",
            qr.render::<unicode::Dense1x2>().quiet_zone(true).build()
        );
        println!("invite (valid 2 minutes):\n{json}");
    }
    loop {
        tokio::select! {
            Some(e) = events.recv() => println!("{e:?}"),
            _ = tokio::signal::ctrl_c() => return Ok(()),
        }
    }
}
