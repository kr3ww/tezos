// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use rlp::{Decodable, DecoderError, Encodable};

use serde::{Deserialize, Serialize};
use tezos_ethereum::rlp_helpers::next;
use threshold_encryption::decryption_share::DecryptionShare;

use crate::signature::Signature;
use crate::topic::{HasTopic, Topic};
use serde_with::serde_as;

#[serde_as]
#[derive(PartialEq, Eq, Debug, Serialize, Deserialize, Clone)]
pub struct AttestedBlueprint {
    pub blueprint_index: u64,
    #[serde_as(as = "Vec<_>")]
    pub decryption_key_shares: Vec<DecryptionShare>,
    // Signature: signature(keyholder_pubkey, blueprint_index + hash(Transactions) + Decryption_key_shares)
    pub signature: Signature,
}

impl HasTopic for AttestedBlueprint {
    fn topic() -> Topic {
        Topic(1u8)
    }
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
        let blueprint_index: u64 = next(&mut it)?.as_val()?;

        let decryption_key_shares: Vec<DecryptionShare> = next(&mut it)?.as_list()?;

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
        s.append_list(&self.decryption_key_shares);
        s.append(&self.signature);
    }
}

#[allow(unused_imports)]
mod tests {
    use crate::signature;

    use super::*;
    use rlp::{Rlp, RlpStream};

    #[test]
    fn test_attested_blueprint_encoding_decoding_roundtrip() {
        let blueprint_index = 1000u64;
        let mut decryption_key_shares: Vec<DecryptionShare> = vec![];
        decryption_key_shares.push(DecryptionShare {
            authority: 0,
            share: [1; 48],
        });
        decryption_key_shares.push(DecryptionShare {
            authority: 1,
            share: [2; 48],
        });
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
