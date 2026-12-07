use crate::Error;
use pocketdesk_protocol::{decode_message, encode_frame, encode_message, FrameDecoder, Message};
use tokio::io::{split, AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt, WriteHalf};
use tokio::sync::mpsc;
use tokio::task::JoinHandle;

pub(crate) struct Conn<T> {
    w: WriteHalf<T>,
    pub rx: mpsc::Receiver<Result<Message, Error>>,
    reader: JoinHandle<()>,
}

impl<T: AsyncRead + AsyncWrite + Send + 'static> Conn<T> {
    pub fn new(io: T) -> Self {
        let (r, w) = split(io);
        let (tx, rx) = mpsc::channel(32);
        Conn {
            w,
            rx,
            reader: tokio::spawn(read_loop(r, tx)),
        }
    }

    pub async fn send(&mut self, m: &Message) -> Result<(), Error> {
        let f = encode_frame(&encode_message(m)).map_err(Error::Frame)?;
        self.w.write_all(&f).await.map_err(Error::Io)
    }

    pub async fn recv(&mut self) -> Result<Message, Error> {
        self.rx.recv().await.unwrap_or(Err(Error::Closed))
    }
}

impl<T> Drop for Conn<T> {
    fn drop(&mut self) {
        self.reader.abort();
    }
}

async fn read_loop<R: AsyncRead + Unpin>(mut r: R, tx: mpsc::Sender<Result<Message, Error>>) {
    let mut dec = FrameDecoder::default();
    let mut buf = [0u8; 4096];
    loop {
        match r.read(&mut buf).await {
            Ok(0) => return drop(tx.send(Err(Error::Closed)).await),
            Err(e) => return drop(tx.send(Err(Error::Io(e))).await),
            Ok(n) => dec.push(&buf[..n]),
        }
        loop {
            match dec.next_frame() {
                Ok(None) => break,
                Err(e) => return drop(tx.send(Err(Error::Frame(e))).await),
                // Unparseable payloads and unknown types are skipped, never fatal.
                Ok(Some(f)) => match decode_message(&f) {
                    None | Some(Message::Unknown) => {}
                    Some(m) => {
                        if tx.send(Ok(m)).await.is_err() {
                            return;
                        }
                    }
                },
            }
        }
    }
}
