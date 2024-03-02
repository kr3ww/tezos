// SPDX-FileCopyrightText: 2023-2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! TPKE related structures.
//! 
//! When kernel receives a blueprint it has to verify that:
//!     1. The payload (set of transactions) is the same as the one
//!        sequencer sent to the key holders;
//!     2. The key shares were actually provided by the key holders;
//!     3. Key holders have attested this payload;
//!     4. There are enough attestations to proceed.
//! 
//! In order to do that it has to verify a bunch of signatures,
//! which means that the according public keys have to be available.
//! 
//! Once the verification is done (and successful) kernel has to write
//! the key shares and pre-combined keys to the storage so that the
//! TPKE precompile can later use them for decryption.

use std::collections::BTreeMap;

use primitive_types::H256;
use rlp::{RlpEncodable, RlpDecodable, DecoderError};
use tezos_ethereum::rlp_helpers;

/// TPKE header is part of the extended blueprint that is
/// submitted to the inbox by the sequencer.
#[derive(Debug, RlpEncodable, RlpDecodable)]
pub struct TpkeHeader {
    /// Aggregated and validated (!) responses from key holders.
    contributions: Vec<TpkeContribution>,
    /// Sequencer tries to combine/decrypt key shares in advance,
    /// for every encrypted bundle found in the blueprint.
    pre_combined_keys: BundleAddressedMap,
    /// Sequencer's signature over blueprint payload (transactions) 
    /// + parent hash (commitment to ordering).
    signature: Vec<u8>,
}

#[derive(Debug, RlpEncodable, RlpDecodable)]
pub struct TpkeContribution {
    /// Key holder ID (index as per DKG setup).
    key_holder_id: u8,
    /// Key holder provides decryption shares for all encrypted
    /// bundles found in the blueprint (except for invalid ones).
    key_shares: BundleAddressedMap,
    /// Key holder's signature over produced key shares
    /// + sequencer's signature (basically this is an attestation).
    signature: Vec<u8>,
}

#[derive(Debug)]
pub struct BundleAddressedMap(pub BTreeMap<H256, Vec<u8>>);

#[derive(Debug, RlpEncodable, RlpDecodable)]
pub struct TpkeAuthority {
    key_holder_id: u8,
    public_key: Vec<u8>,
}

impl rlp::Encodable for BundleAddressedMap {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.begin_list(self.0.len());
        for (bundle_hash, value) in self.0.iter() {
            stream.begin_list(2);
            rlp_helpers::append_h256(stream, *bundle_hash);
            stream.append_list(value);
        }
    }
}

impl rlp::Decodable for BundleAddressedMap {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }

        let mut inner = BTreeMap::new();
        for item_decoder in decoder.iter() {
            if !item_decoder.is_list() {
                return Err(DecoderError::RlpExpectedToBeList);
            }
            if !item_decoder.item_count()? != 2 {
                return Err(DecoderError::RlpIncorrectListLen);
            }

            let mut it = item_decoder.iter();

            let bundle_hash =
                rlp_helpers::decode_field_h256(&rlp_helpers::next(&mut it)?, "bundle hash")?;
            let value = rlp_helpers::decode_list(&rlp_helpers::next(&mut it)?, "value")?;
            inner.insert(bundle_hash, value);
        }

        Ok(BundleAddressedMap(inner))
    }
}
