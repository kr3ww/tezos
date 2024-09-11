// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::collections::HashMap;

use rlp::{Decodable, DecoderError, Encodable, Rlp};
use tezos_ethereum::rlp_helpers::next;
use threshold_encryption::decryption_share::DecryptionShare;

use crate::signature::Signature;

#[derive(PartialEq, Eq, Debug)]
struct AttestedBlueprint {
    blueprint_index: usize,
    // Decryption_key_shares: Map<tx index in blueprint, keyShare>,
    decryption_key_shares: HashMap<usize, DecryptionShare>,
    // Signature: signature(keyholder_pubkey, blueprint_index + hash(Transactions) + Decryption_key_shares)
    signature: Signature,
}

impl Decodable for AttestedBlueprint {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if decoder.item_count()? != 3 {
            return Err(DecoderError::RlpIncorrectListLen);
        }
        let mut it = decoder.iter();
        let blueprint_index: usize = next(&mut it)?.as_val()?;

        let decryption_key_shares_rlp: Rlp = next(&mut it)?;
        let mut decryption_key_shares = HashMap::new();

        for pair_rlp in &decryption_key_shares_rlp {
            let key: usize = pair_rlp.val_at(0)?;
            let value: DecryptionShare = pair_rlp.val_at(1)?;
            decryption_key_shares.insert(key, value);
        }

        let signature: Signature = next(&mut it)?.as_val()?;

        Ok(AttestedBlueprint {
            blueprint_index,
            decryption_key_shares,
            signature,
        })
    }
}

impl Encodable for AttestedBlueprint {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        s.begin_list(3);
        s.append(&self.blueprint_index);
        s.begin_list(self.decryption_key_shares.len());

        for (key, value) in &self.decryption_key_shares {
            s.begin_list(2);
            s.append(key);
            s.append(value);
        }
        s.append(&self.signature);
    }
}

#[allow(unused_imports)]
mod tests {
    use crate::signature;

    use super::*;
    use rlp::RlpStream;

    #[test]
    fn test_attested_blueprint_encoding_decoding_roundtrip() {
        let blueprint_index: usize = 1000;
        let mut decryption_key_shares: HashMap<usize, DecryptionShare> = HashMap::new();
        decryption_key_shares.insert(
            1,
            DecryptionShare {
                authority: 0,
                share: [1; 48],
            },
        );
        decryption_key_shares.insert(
            2,
            DecryptionShare {
                authority: 1,
                share: [2; 48],
            },
        );
        let signature = Signature::zero();

        let attested_blueprint = AttestedBlueprint {
            blueprint_index,
            decryption_key_shares,
            signature,
        };

        let mut stream = RlpStream::new();
        attested_blueprint.rlp_append(&mut stream);
        let rlp_bytes = stream.out();

        // Decode the RLP back to AttestedBlueprint
        let rlp = Rlp::new(&rlp_bytes);
        let decoded: AttestedBlueprint = AttestedBlueprint::decode(&rlp).unwrap();
        assert_eq!(attested_blueprint, decoded);
    }
}
