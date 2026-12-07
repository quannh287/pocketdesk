//! Message types, framing, versioning (sans-io). See docs/protocol.md.

mod frame;
mod message;

pub use frame::{encode_frame, FrameDecoder, FrameError, MAX_PAYLOAD};
pub use message::{decode_message, encode_message, AckError, Message, Panel, PV};
