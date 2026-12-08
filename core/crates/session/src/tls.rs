//! Mutual TLS 1.3 with self-signed certificates and SHA-256 fingerprint pinning.

use crate::Error;
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{ring, verify_tls13_signature, CryptoProvider};
use rustls::pki_types::{CertificateDer, PrivatePkcs8KeyDer, ServerName, UnixTime};
use rustls::server::danger::{ClientCertVerified, ClientCertVerifier};
use rustls::{
    ClientConfig, DigitallySignedStruct, DistinguishedName, ServerConfig, SignatureScheme,
};
use sha2::{Digest, Sha256};
use std::sync::Arc;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio_rustls::{TlsAcceptor, TlsConnector, TlsStream};

pub type Fp = [u8; 32];

pub fn fingerprint(cert_der: &[u8]) -> Fp {
    Sha256::digest(cert_der).into()
}

/// Whom to accept. `Any` is only for the pairing window, where the proof binds the fingerprint.
#[derive(Clone, Debug)]
pub enum Trust {
    Any,
    Only(Vec<Fp>),
}

impl Trust {
    fn allows(&self, cert: &CertificateDer<'_>) -> bool {
        match self {
            Trust::Any => true,
            Trust::Only(l) => l.contains(&fingerprint(cert)),
        }
    }
}

#[derive(Clone)]
pub struct Identity {
    cert: Vec<u8>,
    key: Vec<u8>,
}

impl Identity {
    pub fn generate() -> Result<Self, Error> {
        let k = rcgen::generate_simple_self_signed(vec!["pocketdesk".into()])
            .map_err(|e| Error::Tls(e.to_string()))?;
        Ok(Identity {
            cert: k.cert.der().to_vec(),
            key: k.key_pair.serialize_der(),
        })
    }

    pub fn from_der(cert: Vec<u8>, key: Vec<u8>) -> Self {
        Identity { cert, key }
    }

    pub fn fp(&self) -> Fp {
        fingerprint(&self.cert)
    }

    pub fn cert_der(&self) -> &[u8] {
        &self.cert
    }

    pub fn key_der(&self) -> &[u8] {
        &self.key
    }

    fn parts(&self) -> (Vec<CertificateDer<'static>>, PrivatePkcs8KeyDer<'static>) {
        (
            vec![CertificateDer::from(self.cert.clone())],
            PrivatePkcs8KeyDer::from(self.key.clone()),
        )
    }
}

// Deprecated only for lacking post-quantum suites, which a pinned LAN link does not need.
#[allow(deprecated)]
fn provider() -> Arc<CryptoProvider> {
    Arc::new(ring::default_provider())
}

#[derive(Debug)]
struct Pin {
    trust: Trust,
    provider: Arc<CryptoProvider>,
}

impl Pin {
    fn new(trust: Trust) -> Arc<Self> {
        Arc::new(Pin {
            trust,
            provider: provider(),
        })
    }

    fn check(&self, cert: &CertificateDer<'_>) -> Result<(), rustls::Error> {
        if self.trust.allows(cert) {
            Ok(())
        } else {
            Err(rustls::Error::General(format!(
                "certificate fingerprint {} not pinned",
                &crate::pair::hex(&fingerprint(cert))[..8]
            )))
        }
    }

    fn sig13(
        &self,
        m: &[u8],
        c: &CertificateDer<'_>,
        d: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        verify_tls13_signature(m, c, d, &self.provider.signature_verification_algorithms)
    }

    fn schemes(&self) -> Vec<SignatureScheme> {
        self.provider
            .signature_verification_algorithms
            .supported_schemes()
    }
}

impl ServerCertVerifier for Pin {
    fn verify_server_cert(
        &self,
        end: &CertificateDer<'_>,
        _: &[CertificateDer<'_>],
        _: &ServerName<'_>,
        _: &[u8],
        _: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        self.check(end).map(|_| ServerCertVerified::assertion())
    }
    fn verify_tls12_signature(
        &self,
        _: &[u8],
        _: &CertificateDer<'_>,
        _: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        Err(rustls::Error::General("TLS 1.2 is not allowed".into()))
    }
    fn verify_tls13_signature(
        &self,
        m: &[u8],
        c: &CertificateDer<'_>,
        d: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.sig13(m, c, d)
    }
    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.schemes()
    }
}

impl ClientCertVerifier for Pin {
    fn root_hint_subjects(&self) -> &[DistinguishedName] {
        &[]
    }
    fn verify_client_cert(
        &self,
        end: &CertificateDer<'_>,
        _: &[CertificateDer<'_>],
        _: UnixTime,
    ) -> Result<ClientCertVerified, rustls::Error> {
        self.check(end).map(|_| ClientCertVerified::assertion())
    }
    fn verify_tls12_signature(
        &self,
        _: &[u8],
        _: &CertificateDer<'_>,
        _: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        Err(rustls::Error::General("TLS 1.2 is not allowed".into()))
    }
    fn verify_tls13_signature(
        &self,
        m: &[u8],
        c: &CertificateDer<'_>,
        d: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.sig13(m, c, d)
    }
    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.schemes()
    }
}

fn tls_err(e: impl std::fmt::Display) -> Error {
    Error::Tls(e.to_string())
}

fn peer_fp<S>(s: &TlsStream<S>) -> Result<Fp, Error> {
    let certs = match s {
        TlsStream::Client(c) => c.get_ref().1.peer_certificates(),
        TlsStream::Server(c) => c.get_ref().1.peer_certificates(),
    };
    certs
        .and_then(|c| c.first())
        .map(|c| fingerprint(c))
        .ok_or(Error::Tls("no peer certificate".into()))
}

/// Dialing side (the host). Returns the stream and the peer's fingerprint.
pub async fn connect<T>(io: T, me: &Identity, peer: Trust) -> Result<(TlsStream<T>, Fp), Error>
where
    T: AsyncRead + AsyncWrite + Unpin,
{
    let (certs, key) = me.parts();
    let cfg = ClientConfig::builder_with_provider(provider())
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(tls_err)?
        .dangerous()
        .with_custom_certificate_verifier(Pin::new(peer))
        .with_client_auth_cert(certs, key.into())
        .map_err(tls_err)?;
    let name = ServerName::try_from("pocketdesk").expect("static name");
    let s = TlsConnector::from(Arc::new(cfg))
        .connect(name, io)
        .await
        .map_err(tls_err)?;
    let s = TlsStream::Client(s);
    let fp = peer_fp(&s)?;
    Ok((s, fp))
}

/// Listening side (the phone). Client certificates are mandatory.
pub async fn accept<T>(io: T, me: &Identity, peer: Trust) -> Result<(TlsStream<T>, Fp), Error>
where
    T: AsyncRead + AsyncWrite + Unpin,
{
    let (certs, key) = me.parts();
    let cfg = ServerConfig::builder_with_provider(provider())
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(tls_err)?
        .with_client_cert_verifier(Pin::new(peer))
        .with_single_cert(certs, key.into())
        .map_err(tls_err)?;
    let s = TlsAcceptor::from(Arc::new(cfg))
        .accept(io)
        .await
        .map_err(tls_err)?;
    let s = TlsStream::Server(s);
    let fp = peer_fp(&s)?;
    Ok((s, fp))
}

/// Server side for clients that cannot hold a key pair (the Kindle panel, ADR 0016): the host
/// still proves itself with the pinned certificate, the client authenticates inside the stream.
pub async fn accept_open<T>(io: T, me: &Identity) -> Result<TlsStream<T>, Error>
where
    T: AsyncRead + AsyncWrite + Unpin,
{
    let (certs, key) = me.parts();
    let cfg = ServerConfig::builder_with_provider(provider())
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(tls_err)?
        .with_no_client_auth()
        .with_single_cert(certs, key.into())
        .map_err(tls_err)?;
    let s = TlsAcceptor::from(Arc::new(cfg))
        .accept(io)
        .await
        .map_err(tls_err)?;
    Ok(TlsStream::Server(s))
}
