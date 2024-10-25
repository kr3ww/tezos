use std::{str::FromStr, time::Duration};

use dsn_core::types::Proposal;
use dsn_types::{attested_blueprint::AttestedBlueprint, signature::Signature};
use ethers::{abi::Log, types::H160, utils::hex};
use libsecp256k1::SecretKey;
use rlp::{DecoderError, Rlp};
use sha3::{Digest, Keccak256};
use tezos_ethereum::tx_common::EthereumTransactionCommon;
use threshold_encryption::{
    decryption_share::DecryptionShare, encrypted_payload::EncryptedPayload,
    key_shares::SecretKeyShare,
};
use tokio::time::sleep;

pub struct MockKeyholder {
    pub authority: u8,
    pub network_delay: u64,
    pub secret_key_share: SecretKeyShare,
    pub signing_key: SecretKey,
}

impl MockKeyholder {
    pub async fn provide_decryption_share(&self, proposal: &Proposal) -> Option<AttestedBlueprint> {
        //sleep(Duration::from_millis(self.network_delay)).await;
        let hexes: Vec<String> = proposal.transactions.clone().iter().map(|e| hex::encode(e.0.clone())).collect();
        println!("Transactions in proposal KH {:?}", hexes);

        let mut decryption_shares = vec![];
        for tx in &proposal.transactions {
            if let Ok(transaction) = EthereumTransactionCommon::try_from(tx.0.as_slice()) {
                let from: H160 = transaction.to.unwrap();
                /*if !from.eq(&H160::from_str("0x93a831bb4d09873b2dc49eccfe74dd63b16ddd7c").unwrap())
                {
                    println!("not to bundler");
                    return None;
                }*/
                if transaction.data.is_empty() {
                    println!("empty tx data for tx {:?}", transaction);
                    return None;
                }
                let rlp = Rlp::new(&transaction.data);
                println!("tx data = {:?}\n", transaction.data);
                let encrypted_payload_result: Result<EncryptedPayload, DecoderError> = rlp.as_val();
                if let Ok(encrypted_payload) = encrypted_payload_result {
                    // println!("tx data parsed correctly!!!!!!\n");
                    let uhw_result = encrypted_payload.ciphertext.verify_decode();
                    if let Ok(uhw) = uhw_result {
                        let decryption_share =
                            DecryptionShare::create(&uhw, &self.secret_key_share);
                        decryption_shares.push(decryption_share);
                        // println!("decryption share produced correctly!!!!!!\n");
                    } else {
                        println!("DecryptionShare::create");
                        return None;
                    }
                } else {
                    println!("not an encrypted_payload_result");
                    return None;
                }
            } else {
                println!("EthereumTransactionCommon");
                return None;
            }
        }
        let mut content_to_sign: Vec<u8> = vec![];
        content_to_sign.extend_from_slice(&proposal.current_blueprint_number.to_le_bytes());

        println!("computed DSHs {:?}", decryption_shares);
        // TODO: compute and sign tx_ordering
        let decryption_shares_bytes: Vec<u8> = decryption_shares
            .clone()
            .into_iter()
            .map(|share| rlp::encode(&share))
            .flat_map(|b| b.as_ref().to_vec())
            .collect();
        content_to_sign.extend_from_slice(decryption_shares_bytes.as_slice());
        let digest: [u8; 32] = Keccak256::digest(content_to_sign).into();
        let signature = Signature::create(&digest, &self.signing_key);
        Some(AttestedBlueprint {
            blueprint_index: proposal.current_blueprint_number,
            decryption_key_shares: decryption_shares,
            signature,
        })
    }
}
