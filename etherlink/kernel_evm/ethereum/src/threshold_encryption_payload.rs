use std::collections::BTreeMap;

use dsn_types::signature::{public_key_to_h160, Signature};
use primitive_types::H160;
use rlp::{Decodable, DecoderError, Encodable, Rlp};
use sha3::{Digest, Keccak256};
use threshold_encryption::{
    decryption_share::{DecryptionShare, DSH},
    encrypted_payload::EncryptedPayload,
    key_shares::PublicKeyShare,
};

use crate::{
    rlp_helpers::{decode_list, next},
    tx_common::EthereumTransactionCommon,
};

pub const BUNDLE_HASH_SIZE: usize = 32;

pub type BundleHash = [u8; BUNDLE_HASH_SIZE];

pub const SEQUENCER_ADDRESS: u64 = 42; // Placeholder. TODO: Needs to be retrieved

#[allow(dead_code)]
pub struct VerifyBundleResult {
    pub is_valid: bool,
    pub misbehaving_parties: Vec<H160>,
}

#[derive(Debug, PartialEq, Clone)]
pub struct BundleContent {
    pub decryption_shares: Vec<DecryptionShare>,
    pub signatures: Vec<Signature>,
    pub decrypted_transations: Vec<EthereumTransactionCommon>, // If decryption failed in the sequencer, this list would be empty
}

impl Encodable for BundleContent {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        s.begin_list(3);
        s.append_list(&self.decryption_shares);
        s.append_list(&self.signatures);
        s.append_list(&self.decrypted_transations);
    }
}

impl Decodable for BundleContent {
    fn decode(decoder: &Rlp) -> Result<Self, DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if decoder.item_count()? != 3 {
            return Err(DecoderError::RlpIncorrectListLen);
        }
        let mut it = decoder.iter();
        let decryption_shares: Vec<DecryptionShare> =
            decode_list(&next(&mut it)?, "decryption_shares")?;
        let signatures: Vec<Signature> = decode_list(&next(&mut it)?, "signatures")?;
        let decrypted_transations: Vec<EthereumTransactionCommon> =
            decode_list(&next(&mut it)?, "decrypted_transations")?;
        Ok(Self {
            decryption_shares,
            signatures,
            decrypted_transations,
        })
    }
}

#[derive(Debug, PartialEq, Clone)]
pub struct ThresholdEncryptionPayload {
    pub original_transaction: EthereumTransactionCommon,
    pub bundle_content: BundleContent,
}

impl Encodable for ThresholdEncryptionPayload {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        s.begin_list(2);
        s.append(&self.original_transaction);
        s.append(&self.bundle_content);
    }
}

impl Decodable for ThresholdEncryptionPayload {
    fn decode(decoder: &rlp::Rlp<'_>) -> Result<Self, rlp::DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if decoder.item_count()? != 2 {
            return Err(DecoderError::RlpIncorrectListLen);
        }

        let mut it = decoder.iter();
        let original_transaction: EthereumTransactionCommon = next(&mut it)?.as_val()?;
        let bundle_content: BundleContent = next(&mut it)?.as_val()?;

        Ok(Self {
            original_transaction,
            bundle_content,
        })
    }
}

fn get_bundle_hash(transactions: &[EthereumTransactionCommon]) -> BundleHash {
    let concat_bytes: Vec<u8> = transactions
        .iter()
        .map(|tx| Keccak256::digest(tx.to_bytes()).into())
        .flat_map(|array: [u8; 32]| array.to_vec())
        .collect();
    Keccak256::digest(concat_bytes).into()
}

fn read_bundle_hash_from_original_transaction(
    transaction: &EthereumTransactionCommon,
) -> Option<BundleHash> {
    if transaction.data.len() < 32 {
        None
    } else {
        Some(transaction.data[..32].try_into().unwrap())
    }
}

impl ThresholdEncryptionPayload {
    pub fn verify_bundle(
        &self,
        keyholder_keyshare_map: BTreeMap<H160, PublicKeyShare>,
    ) -> VerifyBundleResult {
        if let Some(expected_bundle_hash) =
            read_bundle_hash_from_original_transaction(&self.original_transaction)
        {
            let mut signed_decryption_shares: BTreeMap<&DecryptionShare, H160> =
                BTreeMap::new();
            if self.bundle_content.decryption_shares.len()
                == self.bundle_content.signatures.len()
            {
                // Verification of attestation
                for i in 0..self.bundle_content.decryption_shares.len() {
                    let decryption_share = &self.bundle_content.decryption_shares[i];
                    let mut decryption_share_bytes =
                        decryption_share.rlp_bytes().to_vec();
                    decryption_share_bytes.extend_from_slice(&expected_bundle_hash);
                    let digest: [u8; 32] =
                        Keccak256::digest(decryption_share_bytes).into();
                    if let Ok(pub_key) =
                        self.bundle_content.signatures[i].recover_pubkey(&digest)
                    {
                        let signer = public_key_to_h160(&pub_key);
                        if keyholder_keyshare_map.contains_key(&signer) {
                            signed_decryption_shares.insert(decryption_share, signer);
                        }
                    }
                }
            } else {
                return VerifyBundleResult {
                    is_valid: false,
                    misbehaving_parties: vec![],
                };
            }
            if !self.bundle_content.decrypted_transations.is_empty() {
                // Sequencer indicates that the bundle is valid, and it is
                if get_bundle_hash(&self.bundle_content.decrypted_transations)
                    == expected_bundle_hash
                {
                    VerifyBundleResult {
                        is_valid: true,
                        misbehaving_parties: vec![],
                    }
                } else {
                    // Sequencer wrongly claims that bundle is valid
                    VerifyBundleResult {
                        is_valid: false,
                        misbehaving_parties: vec![H160::from_low_u64_be(
                            SEQUENCER_ADDRESS,
                        )],
                    }
                }
            } else {
                // Sequencer indicates that the bundle is invalid. The kernel needs to identify misbehaving parties

                let rlp = Rlp::new(&self.original_transaction.data[32..]);

                let encrypted_payload_result: Result<EncryptedPayload, DecoderError> =
                    rlp.as_val();

                match encrypted_payload_result {
                    Ok(encrypted_payload) => {
                        let uhw_result = encrypted_payload.ciphertext.verify_decode();
                        match uhw_result {
                            Ok(uhw) => {
                                let mut misbehaving_parties: Vec<H160> = vec![];
                                let mut valid_decryption_shares: Vec<DSH> = vec![];
                                for &decryption_share in signed_decryption_shares.keys() {
                                    let public_key_share = keyholder_keyshare_map
                                        .get(
                                            signed_decryption_shares
                                                .get(decryption_share)
                                                .unwrap(),
                                        )
                                        .unwrap();
                                    if let Ok(dsh) = decryption_share
                                        .verify_decode(&uhw, public_key_share)
                                    {
                                        valid_decryption_shares.push(dsh);
                                    } else {
                                        let key_holder_address = signed_decryption_shares
                                            .get(decryption_share)
                                            .copied()
                                            .unwrap_or_default();
                                        misbehaving_parties.push(key_holder_address);
                                    }
                                }
                                if valid_decryption_shares.len() >= 4 {
                                    if let Ok(key) = DecryptionShare::combine(
                                        &valid_decryption_shares[..4],
                                    ) {
                                        if let Ok(decrypted_transactions_bytes) =
                                            encrypted_payload.decrypt_checked(&key)
                                        {
                                            let concat_bytes: Vec<u8> =
                                                decrypted_transactions_bytes
                                                    .into_iter()
                                                    .flatten()
                                                    .collect();
                                            let hash: BundleHash =
                                                Keccak256::digest(concat_bytes).into();
                                            if hash == expected_bundle_hash {
                                                // bundles was originally valid, sequencer claims that it's not
                                                misbehaving_parties.push(
                                                    H160::from_low_u64_be(
                                                        SEQUENCER_ADDRESS,
                                                    ),
                                                );
                                                VerifyBundleResult {
                                                    is_valid: false,
                                                    misbehaving_parties,
                                                }
                                            } else {
                                                // payload/hash does not match from the bundler
                                                misbehaving_parties.push(
                                                    self.original_transaction
                                                        .caller()
                                                        .unwrap(),
                                                );
                                                VerifyBundleResult {
                                                    is_valid: false,
                                                    misbehaving_parties,
                                                }
                                            }
                                        } else {
                                            // Decryption of transactions failed for the bundle
                                            misbehaving_parties.push(
                                                self.original_transaction
                                                    .caller()
                                                    .unwrap(),
                                            );
                                            VerifyBundleResult {
                                                is_valid: false,
                                                misbehaving_parties,
                                            }
                                        }
                                    } else {
                                        // Invalid ciphertext from the bundler
                                        misbehaving_parties.push(
                                            self.original_transaction.caller().unwrap(),
                                        );
                                        VerifyBundleResult {
                                            is_valid: false,
                                            misbehaving_parties,
                                        }
                                    }
                                } else {
                                    // Cannot determine whether the bundle misbehaved due without enough decryption shares
                                    VerifyBundleResult {
                                        is_valid: false,
                                        misbehaving_parties,
                                    }
                                }
                            }
                            Err(_) => {
                                // Invalid ciphertext
                                // Theoretically this should never happen under our security model,
                                // since the keyholder would refuse to process invalid ciphertext
                                VerifyBundleResult {
                                    is_valid: false,
                                    misbehaving_parties: vec![],
                                }
                            }
                        }
                    }
                    Err(_) => {
                        // Encrypted Payload cannot be parsed
                        // Theoretically this should never happen under our security model,
                        // since the keyholder would refuse to process invalid ciphertext
                        VerifyBundleResult {
                            is_valid: false,
                            misbehaving_parties: vec![],
                        }
                    }
                }
            }
        } else {
            VerifyBundleResult {
                is_valid: false,
                misbehaving_parties: vec![self.original_transaction.caller().unwrap()],
            }
        }
    }
}
