// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use blsttc::G1Affine;
use rlp::{DecoderError, RlpDecodable, RlpEncodable};
use tezos_ethereum::rlp_helpers;

pub const G1_COMPRESSED_SIZE: usize = 96;

pub struct TpkeDecryptionSharesIter {
    shares: Vec<TpkeDecryptionShare>,
    ptr: usize,
}

#[derive(Debug, Default, RlpDecodable, RlpEncodable)]
pub struct TpkeDecryptionShares(pub Vec<TpkeDecryptionShare>);

#[derive(Debug)]
pub struct TpkeDecryptionShare {
    pub key_holder_id: u8,
    pub raw_bytes: [u8; G1_COMPRESSED_SIZE],
}

impl TpkeDecryptionSharesIter {
    pub fn new(shares: Vec<TpkeDecryptionShare>) -> Self {
        Self { shares, ptr: 0 }
    }
}

impl TpkeDecryptionShares {
    pub fn with_capacity(capacity: usize) -> Self {
        Self(Vec::with_capacity(capacity))
    }

    pub fn push(&mut self, key_holder_id: u8, raw_bytes: [u8; G1_COMPRESSED_SIZE]) {
        self.0.push(TpkeDecryptionShare {
            key_holder_id,
            raw_bytes,
        });
    }

    pub fn into_iter(self) -> TpkeDecryptionSharesIter {
        TpkeDecryptionSharesIter::new(self.0)
    }

    pub fn len(&self) -> usize {
        self.0.len()
    }
}

impl TpkeDecryptionShare {
    pub fn parse_checked(&self) -> Option<(u8, G1Affine)> {
        G1Affine::from_uncompressed_unchecked(&self.raw_bytes)
            .map(|elt| (self.key_holder_id, elt))
            .into()
    }
}

impl Iterator for TpkeDecryptionSharesIter {
    type Item = (u8, G1Affine);

    fn next(&mut self) -> Option<Self::Item> {
        while self.ptr < self.shares.len() {
            self.ptr += 1;
            if let Some(dsh) = self.shares[self.ptr - 1].parse_checked() {
                return Some(dsh);
            }
        }
        None
    }
}

impl rlp::Encodable for TpkeDecryptionShare {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.begin_list(2);
        stream.append(&self.key_holder_id);
        stream.append_iter(self.raw_bytes);
    }
}

impl rlp::Decodable for TpkeDecryptionShare {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if decoder.item_count()? != 2 {
            return Err(DecoderError::RlpIncorrectListLen);
        }
        let key_holder_id: u8 = decoder.at(0)?.as_val()?;
        let raw_bytes = rlp_helpers::decode_fixed_byte_array(&decoder.at(1)?)?;
        Ok(TpkeDecryptionShare {
            key_holder_id,
            raw_bytes,
        })
    }
}

#[cfg(test)]
mod tests {}
