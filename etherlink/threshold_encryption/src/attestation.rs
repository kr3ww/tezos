// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::collections::BTreeMap;

use rlp::{Decodable, DecoderError, Encodable, RlpDecodable, RlpEncodable};

use crate::{
    decryption_share::DecryptionShare,
    helpers::{rlp_decode_array, Bytes32},
};

#[derive(Debug, RlpEncodable, RlpDecodable)]
pub struct Attestation {
    pub decryption_shares: DigestMap<DecryptionShare>,
    pub signature: Vec<u8>,
}

#[derive(Debug, Clone, Default)]
pub struct DigestMap<T>(pub BTreeMap<Bytes32, T>);

impl<T: Encodable> rlp::Encodable for DigestMap<T> {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.begin_list(self.0.len());
        for (hash, value) in self.0.iter() {
            stream.begin_list(2).append_iter(*hash).append(value);
        }
    }
}

impl<T: Decodable> rlp::Decodable for DigestMap<T> {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        let mut inner = BTreeMap::new();
        for item_decoder in decoder.iter() {
            let mut it = item_decoder.iter();
            let hash = rlp_decode_array(&mut it)?;
            let value: T = it
                .next()
                .ok_or(DecoderError::RlpIncorrectListLen)?
                .as_val()?;
            inner.insert(hash, value);
        }
        Ok(DigestMap(inner))
    }
}
