// SPDX-FileCopyrightText: 2024 MystenLabs
// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use x509_parser::{certificate::X509Certificate, nom::AsBytes, prelude::FromDer};

use crate::error::P2PError;

/// Length of a PeerId, based on the length of an ed25519 public key
const PEER_ID_LENGTH: usize = 32;

#[derive(Debug, Copy, Clone, Hash, PartialEq, Eq, PartialOrd, Ord)]
pub struct PeerId(pub [u8; PEER_ID_LENGTH]);

impl PeerId {
    #[cfg(test)]
    fn random() -> Self {
        let mut rng = rand::thread_rng();
        let mut bytes = [0u8; 32];
        rand::RngCore::fill_bytes(&mut rng, &mut bytes[..]);
        Self(bytes)
    }
}

impl std::fmt::Display for PeerId {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let len = f.precision().unwrap_or(PEER_ID_LENGTH);
        for byte in self.0.iter().take(len) {
            write!(f, "{byte:02x}")?;
        }
        Ok(())
    }
}

impl<'de> serde::Deserialize<'de> for PeerId {
    fn deserialize<D>(deserializer: D) -> std::result::Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        use serde::de::Error;

        if deserializer.is_human_readable() {
            let s = <String>::deserialize(deserializer)?;

            hex::FromHex::from_hex(s)
                .map_err(D::Error::custom)
                .map(Self)
        } else {
            <[u8; PEER_ID_LENGTH]>::deserialize(deserializer).map(Self)
        }
    }
}

impl serde::Serialize for PeerId {
    fn serialize<S>(&self, serializer: S) -> std::result::Result<S::Ok, S::Error>
    where
        S: serde::Serializer,
    {
        if serializer.is_human_readable() {
            hex::encode(self.0).serialize(serializer)
        } else {
            self.0.serialize(serializer)
        }
    }
}

impl TryFrom<&rustls_pki_types::CertificateDer<'_>> for PeerId {
    type Error = P2PError;

    fn try_from(certificate: &rustls_pki_types::CertificateDer) -> Result<Self, Self::Error> {
        let (_, cert) = X509Certificate::from_der(certificate.as_bytes())?;

        let spki = cert.public_key();
        let public_key_bytes =
            <ed25519::pkcs8::PublicKeyBytes as pkcs8::DecodePublicKey>::from_public_key_der(
                spki.raw,
            )?;

        let peer_id = PeerId(public_key_bytes.to_bytes());
        Ok(peer_id)
    }
}

#[cfg(test)]
mod test {
    use super::PeerId;

    #[test]
    fn test_serde_json() {
        let peer_id = PeerId::random();
        let hex = hex::encode(peer_id.0);
        let json_hex = format!("\"{hex}\"");

        let json = serde_json::to_string(&peer_id).unwrap();
        let json_peer_id: PeerId = serde_json::from_str(&json_hex).unwrap();

        assert_eq!(json, json_hex);
        assert_eq!(peer_id, json_peer_id);
    }
}
