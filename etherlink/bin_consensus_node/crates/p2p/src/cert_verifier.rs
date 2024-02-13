// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::{collections::HashSet, sync::Arc};

use anyhow::anyhow;
use rustls::{
    client::danger::HandshakeSignatureValid, DigitallySignedStruct, DistinguishedName, OtherError,
    SignatureScheme,
};
use rustls_pki_types::{CertificateDer, ServerName, UnixTime};
use webpki::{KeyUsage, SubjectNameRef};

use crate::{error::AsStdError, PeerId, P2P_SUBJECT_NAME};

#[derive(Clone, Debug)]
pub(crate) struct CertVerifier {
    pub(crate) allowed_peers: HashSet<PeerId>,
}

impl CertVerifier {
    fn subject_name() -> SubjectNameRef<'static> {
        webpki::SubjectNameRef::try_from_ascii_str(P2P_SUBJECT_NAME).unwrap()
    }

    fn verify_peer(
        &self,
        end_entity: &rustls_pki_types::CertificateDer<'_>,
    ) -> Result<(), rustls::Error> {
        let peer_id: PeerId = end_entity
            .try_into()
            .map_err(|e| other_error(anyhow!("failed to extract peer ID: {e}")))?;

        if !self.allowed_peers.contains(&peer_id) {
            return Err(other_error(anyhow!("unexpected peer ID {:?}", peer_id)));
        }

        Ok(())
    }

    fn verify_cert(
        &self,
        end_entity: &rustls_pki_types::CertificateDer<'_>,
        intermediates: &[rustls_pki_types::CertificateDer<'_>],
        now: UnixTime,
        usage: KeyUsage,
    ) -> Result<(), webpki::Error> {
        // EE cert must appear first.
        let cert = webpki::EndEntityCert::try_from(end_entity.as_ref())?;
        let intermediate_certs: Vec<&[u8]> =
            intermediates.iter().map(|cert| cert.as_ref()).collect();
        // reinterpret the certificate as a root, materializing the self-signed policy
        let trust_anchor = webpki::TrustAnchor::try_from_cert_der(end_entity.as_ref())?;
        let time = webpki::Time::from_seconds_since_unix_epoch(now.as_secs());

        cert.verify_for_usage(
            &[&webpki::ED25519],
            &[trust_anchor],
            &intermediate_certs,
            time,
            usage,
            &[],
        )?;

        // Ensure the cert is valid for the network name
        cert.verify_is_valid_for_subject_name(Self::subject_name())
    }
}

/// A `ClientCertVerifier` that will ensure that every client provides a valid, expected
/// certificate, without any name checking.
impl rustls::server::danger::ClientCertVerifier for CertVerifier {
    fn offer_client_auth(&self) -> bool {
        true
    }

    fn client_auth_mandatory(&self) -> bool {
        true
    }

    fn root_hint_subjects(&self) -> &[DistinguishedName] {
        &[]
    }

    fn verify_client_cert(
        &self,
        end_entity: &rustls_pki_types::CertificateDer<'_>,
        intermediates: &[rustls_pki_types::CertificateDer<'_>],
        now: UnixTime,
    ) -> Result<rustls::server::danger::ClientCertVerified, rustls::Error> {
        self.verify_peer(end_entity)?;
        self.verify_cert(
            end_entity,
            intermediates,
            now,
            webpki::KeyUsage::client_auth(),
        )
        .map_err(pki_error)?;
        Ok(rustls::server::danger::ClientCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls12_signature(
            message,
            cert,
            dss,
            &rustls::crypto::ring::default_provider().signature_verification_algorithms,
        )
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls13_signature(
            message,
            cert,
            dss,
            &rustls::crypto::ring::default_provider().signature_verification_algorithms,
        )
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        vec![SignatureScheme::ED25519]
    }
}

impl rustls::client::danger::ServerCertVerifier for CertVerifier {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        server_name: &ServerName,
        _ocsp_response: &[u8],
        now: UnixTime,
    ) -> Result<rustls::client::danger::ServerCertVerified, rustls::Error> {
        let dns_name_ref = match server_name {
            rustls_pki_types::ServerName::DnsName(dns_name) => {
                webpki::SubjectNameRef::try_from_ascii_str(dns_name.as_ref())
                    .map_err(|_| rustls::Error::UnsupportedNameType)?
            }
            _ => return Err(rustls::Error::UnsupportedNameType),
        };

        if dns_name_ref.as_ref() != Self::subject_name().as_ref() {
            return Err(other_error(anyhow!(
                "unexpected server name {:?}",
                server_name
            )));
        }

        self.verify_peer(end_entity)?;
        self.verify_cert(
            end_entity,
            intermediates,
            now,
            webpki::KeyUsage::server_auth(),
        )
        .map_err(pki_error)?;
        Ok(rustls::client::danger::ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls12_signature(
            message,
            cert,
            dss,
            &rustls::crypto::ring::default_provider().signature_verification_algorithms,
        )
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls13_signature(
            message,
            cert,
            dss,
            &rustls::crypto::ring::default_provider().signature_verification_algorithms,
        )
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        vec![SignatureScheme::ED25519]
    }
}

fn other_error(error: anyhow::Error) -> rustls::Error {
    rustls::Error::InvalidCertificate(rustls::CertificateError::Other(OtherError(Arc::new(
        AsStdError::from(error),
    ))))
}

fn pki_error(error: webpki::Error) -> rustls::Error {
    use webpki::Error::*;
    match error {
        BadDer | BadDerTime => {
            rustls::Error::InvalidCertificate(rustls::CertificateError::BadEncoding)
        }
        InvalidSignatureForPublicKey
        | UnsupportedSignatureAlgorithm
        | UnsupportedSignatureAlgorithmForPublicKey => {
            rustls::Error::InvalidCertificate(rustls::CertificateError::BadSignature)
        }
        e => other_error(anyhow!("invalid peer certificate: {e}")),
    }
}
