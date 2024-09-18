// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::collections::BTreeMap;

use dsn_core::types::Proposal;
use primitive_types::H160;
use rlp::{Decodable, DecoderError, Encodable};
use sha3::{Digest, Keccak256};
use tezos_ethereum::{
    rlp_helpers::{next, FromRlpBytes},
    tx_common::EthereumTransactionCommon,
};
use threshold_encryption::{
    decryption_share::{self, DecryptionShare},
    encrypted_payload::{self, EncryptedPayload},
    key_shares::PublicKeyShare,
};

use crate::signature::{public_key_to_h160, Signature};

#[derive(PartialEq, Eq, Debug)]
pub struct AttestedBlueprint {
    pub blueprint_index: u64,
    // Decryption_key_shares: Vec<keyShare>,
    pub decryption_key_shares: Vec<DecryptionShare>,
    // Signature: signature(keyholder_pubkey, blueprint_index + hash(Transactions) + Decryption_key_shares)
    pub signature: Signature,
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

impl AttestedBlueprint {
    pub async fn verify_attested_blueprint(
        &self,
        proposal: Proposal,
        keyholder_keyshare_map: BTreeMap<H160, PublicKeyShare>,
    ) -> bool {
        // If one of the decryption shares are invalid, the whole attested_blueprint would be considered invalid
        if self.decryption_key_shares.len() != proposal.transactions.len() {
            return false;
        }
        let mut signed_content = vec![];
        signed_content.extend_from_slice(&self.blueprint_index.to_le_bytes());
        signed_content.extend_from_slice(&proposal.blueprint_hash);
        let decryption_shares_bytes: Vec<u8> = self
            .decryption_key_shares
            .clone()
            .into_iter()
            .map(|share| rlp::encode(&share))
            .flat_map(|b| b.as_ref().to_vec())
            .collect();
        signed_content.extend_from_slice(decryption_shares_bytes.as_slice());
        let digest: [u8; 32] = Keccak256::digest(signed_content).into();
        let public_key_result = self.signature.recover_pubkey(&digest);
        if let Ok(public_key) = public_key_result {
            if let Some(public_keyshare) =
                keyholder_keyshare_map.get(&public_key_to_h160(&public_key))
            {
                for i in 0..self.decryption_key_shares.len() {
                    let decryption_share = &self.decryption_key_shares[i];
                    if let Ok(transaction) =
                        EthereumTransactionCommon::try_from(proposal.transactions[i].0.as_slice())
                    {
                        if let Ok(encrypted_payload) =
                            EncryptedPayload::from_rlp_bytes(&transaction.data[32..])
                        {
                            if let Ok(ciphertext) = encrypted_payload.ciphertext.verify_decode() {
                                if decryption_share
                                    .verify_decode(&ciphertext, public_keyshare)
                                    .is_err()
                                {
                                    return false;
                                }
                            } else {
                                return false;
                            }
                        } else {
                            return false;
                        }
                    } else {
                        return false;
                    }
                }
                true
            } else {
                false
            }
        } else {
            false
        }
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
