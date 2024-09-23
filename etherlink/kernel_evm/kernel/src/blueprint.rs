// SPDX-FileCopyrightText: 2022-2024 TriliTech <contact@trili.tech>
// SPDX-FileCopyrightText: 2023 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2023 Functori <contact@functori.com>
// SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>
//
// SPDX-License-Identifier: MIT

use crate::inbox::Transaction;
use dsn_types::signature::{public_key_to_h160, Signature};
use primitive_types::H160;
use rlp::{Decodable, DecoderError, Encodable};
use sha3::{Digest, Keccak256};
use tezos_ethereum::rlp_helpers::{self, append_timestamp, decode_timestamp};

use tezos_smart_rollup_encoding::timestamp::Timestamp;

/// The blueprint of a block is a list of transactions.
#[derive(PartialEq, Debug, Clone)]
pub struct Blueprint {
    pub transactions: Vec<Transaction>,
    pub timestamp: Timestamp,
    pub keyholder_signatures: Vec<Signature>,
}

impl Blueprint {
    pub fn verify_signature(&self, keyholder_list: Vec<H160>) -> bool {
        let concat_hash: Vec<u8> = self
            .transactions
            .iter()
            .map(|tx| tx.tx_hash)
            .flat_map(|array: [u8; 32]| array.to_vec())
            .collect();
        let expected_hash: [u8; 32] = Keccak256::digest(concat_hash).into();
        let mut valid_signature = 0;
        for signature in &self.keyholder_signatures {
            if signature
                .recover_pubkey(&expected_hash)
                .map(|signer| keyholder_list.contains(&public_key_to_h160(&signer)))
                .unwrap_or(false)
            {
                valid_signature += 1;
            }
        }
        valid_signature >= 5
    }
}

impl Encodable for Blueprint {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        stream.begin_list(3);
        stream.append_list(&self.transactions);
        append_timestamp(stream, self.timestamp);
        stream.append_list(&self.keyholder_signatures);
    }
}

impl Decodable for Blueprint {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }
        if decoder.item_count()? != 3 {
            return Err(DecoderError::RlpIncorrectListLen);
        }

        let mut it = decoder.iter();
        let transactions =
            rlp_helpers::decode_list(&rlp_helpers::next(&mut it)?, "transactions")?;
        let timestamp = decode_timestamp(&rlp_helpers::next(&mut it)?)?;
        let keyholder_signatures = rlp_helpers::decode_list(
            &rlp_helpers::next(&mut it)?,
            "keyholder_signatures",
        )?;

        Ok(Blueprint {
            transactions,
            timestamp,
            keyholder_signatures,
        })
    }
}

#[cfg(test)]
mod tests {

    use super::*;
    use crate::inbox::TransactionContent::Ethereum;
    use primitive_types::{H160, U256};
    use rlp::Rlp;
    use tezos_ethereum::{
        transaction::TRANSACTION_HASH_SIZE, tx_common::EthereumTransactionCommon,
    };

    fn address_from_str(s: &str) -> Option<H160> {
        let data = &hex::decode(s).unwrap();
        Some(H160::from_slice(data))
    }
    fn tx_(i: u64) -> EthereumTransactionCommon {
        EthereumTransactionCommon::new(
            tezos_ethereum::transaction::TransactionType::Legacy,
            Some(U256::one()),
            i,
            U256::from(40000000u64),
            U256::from(40000000u64),
            21000u64,
            address_from_str("423163e58aabec5daa3dd1130b759d24bef0f6ea"),
            U256::from(500000000u64),
            vec![],
            vec![],
            None,
        )
    }

    fn dummy_transaction(i: u8) -> Transaction {
        Transaction {
            tx_hash: [i; TRANSACTION_HASH_SIZE],
            content: Ethereum(tx_(i.into())),
        }
    }

    #[test]
    fn test_encode_blueprint() {
        let proposal = Blueprint {
            transactions: vec![dummy_transaction(0), dummy_transaction(1)],
            timestamp: Timestamp::from(0i64),
            keyholder_signatures: vec![],
        };
        let encoded = proposal.rlp_bytes();
        let decoder = Rlp::new(&encoded);
        let decoded = Blueprint::decode(&decoder).expect("Should be decodable");
        assert_eq!(decoded, proposal);
    }
}
