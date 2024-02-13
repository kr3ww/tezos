// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use pkcs8::EncodePrivateKey;
use rcgen::CertificateParams;
use rustls::server::ResolvesServerCertUsingSni;
use rustls_pki_types::{CertificateDer, PrivateKeyDer};

use crate::{config::CertKeyConfig, error::P2PError, P2P_SUBJECT_NAME};

/// Length of an ed25519 secret key
const SECRET_KEY_LENGTH: usize = 32;

#[derive(Debug, Clone)]
pub struct CertKey(pub(crate) Vec<u8>);

impl TryFrom<&CertKeyConfig> for CertKey {
    type Error = P2PError;

    fn try_from(config: &CertKeyConfig) -> Result<Self, Self::Error> {
        match config {
            CertKeyConfig::HexString(data) => {
                let bytes: [u8; SECRET_KEY_LENGTH] = hex::decode(data)?
                    .try_into()
                    .map_err(|_| P2PError::InvalidCertKeySize)?;
                bytes.try_into()
            }
            CertKeyConfig::PemFile(_path) => {
                todo!()
            }
            CertKeyConfig::Random => {
                let mut rng = rand::thread_rng();
                let mut bytes = [0u8; SECRET_KEY_LENGTH];
                rand::RngCore::fill_bytes(&mut rng, &mut bytes[..]);
                bytes.try_into()
            }
        }
    }
}

impl TryFrom<[u8; SECRET_KEY_LENGTH]> for CertKey {
    type Error = P2PError;

    fn try_from(secret_key: [u8; SECRET_KEY_LENGTH]) -> Result<Self, Self::Error> {
        let key_pair = ed25519::KeypairBytes {
            secret_key,
            // ring cannot handle the optional public key that would be legal der here
            // that is, ring expects PKCS#8 v.1
            public_key: None,
        };

        let key_der = key_pair.to_pkcs8_der()?;
        let key_bytes = key_der.as_bytes().to_vec();
        Ok(Self(key_bytes.into()))
    }
}

impl<'a> Into<PrivateKeyDer<'a>> for &'a CertKey {
    fn into(self) -> PrivateKeyDer<'a> {
        PrivateKeyDer::Pkcs8(self.0.as_slice().into())
    }
}

impl Into<PrivateKeyDer<'static>> for CertKey {
    fn into(self) -> PrivateKeyDer<'static> {
        PrivateKeyDer::Pkcs8(self.0.into())
    }
}

impl CertKey {
    pub fn generate_cert(&self) -> Result<CertificateDer<'static>, P2PError> {
        let key_pair =
            rcgen::KeyPair::from_der_and_sign_algo(self.0.as_ref(), &rcgen::PKCS_ED25519)?;

        let mut cert_params = CertificateParams::new(vec![P2P_SUBJECT_NAME.into()]);
        cert_params.key_pair = Some(key_pair);
        cert_params.distinguished_name = rcgen::DistinguishedName::new();
        cert_params.alg = &rcgen::PKCS_ED25519;

        let cert = rcgen::Certificate::from_params(cert_params)?;
        let cert_bytes = cert.serialize_der()?;
        Ok(cert_bytes.into())
    }

    pub fn create_cert_resolver(
        &self,
        cert: CertificateDer<'static>,
    ) -> Result<ResolvesServerCertUsingSni, P2PError> {
        let mut cert_resolver = rustls::server::ResolvesServerCertUsingSni::new();
        let key = rustls::crypto::ring::sign::any_supported_type(&self.into())?;

        let certified_key = rustls::sign::CertifiedKey::new(vec![cert], key);
        cert_resolver.add(P2P_SUBJECT_NAME, certified_key)?;

        Ok(cert_resolver)
    }
}
