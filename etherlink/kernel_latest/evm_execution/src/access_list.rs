// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use primitive_types::{H160, U256};
use rlp::{Decodable, DecoderError, Rlp};
use tezos_ethereum::rlp_helpers::{check_list, decode_field, decode_option, next};

pub struct TransactionCallObject {
    pub from: Option<H160>,
    pub to: H160,
    pub gas: Option<U256>,
    pub gas_price: Option<U256>,
    pub max_fee_per_gas: Option<U256>,
    pub max_priority_fee_per_gas: Option<U256>,
    pub value: Option<U256>,
    pub data: Option<Vec<u8>>,
}

pub struct CreateAccessListInput {
    pub transaction_call_object: TransactionCallObject,
    pub block: String, // Might be better to introduce a Block Param type... unsure
}

// [TransactionCallObject] field numbers (8) + block parameter (1)
const INPUT_SIZE: usize = 9;

impl Decodable for CreateAccessListInput {
    fn decode(decoder: &Rlp) -> Result<Self, DecoderError> {
        let mut it = decoder.iter();
        check_list(decoder, INPUT_SIZE)?;

        let block = decode_field(&next(&mut it)?, "block")?;
        let from = decode_option(&next(&mut it)?, "from")?;
        let to = decode_field(&next(&mut it)?, "to")?;
        let gas = decode_option(&next(&mut it)?, "from")?;
        let gas_price = decode_option(&next(&mut it)?, "from")?;
        let max_fee_per_gas = decode_option(&next(&mut it)?, "from")?;
        let max_priority_fee_per_gas = decode_option(&next(&mut it)?, "from")?;
        let value = decode_option(&next(&mut it)?, "from")?;
        let data = decode_option(&next(&mut it)?, "from")?;

        Ok(CreateAccessListInput {
            transaction_call_object: TransactionCallObject {
                from,
                to,
                gas,
                gas_price,
                max_fee_per_gas,
                max_priority_fee_per_gas,
                value,
                data,
            },
            block,
        })
    }
}
