use pocketdesk_protocol::*;
use serde_json::Value;

fn load(name: &str) -> Vec<Value> {
    let p = format!("{}/../../testvectors/{name}", env!("CARGO_MANIFEST_DIR"));
    serde_json::from_str(&std::fs::read_to_string(p).unwrap()).unwrap()
}

#[test]
fn messages_round_trip() {
    for v in load("messages.json") {
        let name = v["name"].as_str().unwrap();
        let bytes = serde_json::to_vec(&v["json"]).unwrap();
        let m = decode_message(&bytes).unwrap_or_else(|| panic!("{name}: not parsed"));
        assert_ne!(m, Message::Unknown, "{name}");
        let back: Value = serde_json::from_slice(&encode_message(&m)).unwrap();
        assert_eq!(back, v["json"], "{name}");
    }
}

#[test]
fn frames_match_vectors() {
    for v in load("frames.json") {
        let payload = v["payload_utf8"].as_str().unwrap().as_bytes();
        let hex: String = encode_frame(payload)
            .unwrap()
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        assert_eq!(hex, v["frame_hex"].as_str().unwrap());
    }
}

#[test]
fn decoder_handles_split_and_coalesced() {
    let a = encode_frame(b"{\"a\":1}").unwrap();
    let b = encode_frame(b"{\"b\":2}").unwrap();
    let all: Vec<u8> = a.iter().chain(&b).copied().collect();
    let mut d = FrameDecoder::default();
    for byte in &all[..all.len() - 1] {
        d.push(&[*byte]);
    }
    assert_eq!(d.next_frame().unwrap().unwrap(), b"{\"a\":1}");
    assert_eq!(d.next_frame().unwrap(), None);
    d.push(&all[all.len() - 1..]);
    assert_eq!(d.next_frame().unwrap().unwrap(), b"{\"b\":2}");
}

#[test]
fn bad_lengths_rejected() {
    assert!(encode_frame(b"").is_err());
    assert!(encode_frame(&vec![0; MAX_PAYLOAD + 1]).is_err());
    let mut d = FrameDecoder::default();
    d.push(&[0, 0, 0, 0]);
    assert_eq!(d.next_frame(), Err(FrameError::BadLength(0)));
    let mut d = FrameDecoder::default();
    d.push(&(1u32 << 20).to_be_bytes());
    assert!(d.next_frame().is_err());
}

#[test]
fn unknown_type_and_garbage_are_tolerated() {
    assert_eq!(
        decode_message(br#"{"type":"future","x":1}"#),
        Some(Message::Unknown)
    );
    assert_eq!(decode_message(b"not json"), None);
    let m = decode_message(br#"{"type":"hello","id":"a","name":"n","panel":{"w":1,"h":1,"scale":1.0},"features":[],"extra":1}"#).unwrap();
    assert!(matches!(m, Message::Hello { pv: 1, .. }));
}
