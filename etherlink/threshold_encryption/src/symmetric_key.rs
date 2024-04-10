// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::ops::Deref;

use rand::RngCore;
use rlp::{Decodable, DecoderError, Encodable};

use crate::helpers::Bytes32;

#[derive(Debug, Clone)]
pub struct SymmetricKey(pub Bytes32);

impl SymmetricKey {
    pub fn random<R: RngCore>(rng: &mut R) -> Self {
        let mut key = [0u8; 32];
        rng.fill_bytes(&mut key);
        Self(key)
    }
}

impl Deref for SymmetricKey {
    type Target = Bytes32;

    fn deref(&self) -> &Self::Target {
        &self.0
    }
}

impl From<Bytes32> for SymmetricKey {
    fn from(value: Bytes32) -> Self {
        Self(value)
    }
}

impl Encodable for SymmetricKey {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        s.append_iter(self.0);
    }
}

impl Decodable for SymmetricKey {
    fn decode(rlp: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        let raw_bytes_iter = rlp.data()?;
        if raw_bytes_iter.len() != 32 {
            return Err(DecoderError::RlpIncorrectListLen);
        }
        let mut raw_bytes = [0u8; 32];
        raw_bytes.copy_from_slice(raw_bytes_iter);
        Ok(SymmetricKey(raw_bytes))
    }
}
