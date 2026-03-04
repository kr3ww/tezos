// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use primitive_types::{H160, H256, U256 as PU256};
use rlp::{Decodable, DecoderError, Encodable, Rlp};

use crate::{custom, Error};

// DEV: This struct uses deprecated types and encoding
// It is only here for backwards compatibility
// Remove when represented with revm primitives
#[derive(Debug, Eq, PartialEq, Clone, Default)]
pub struct FaDepositWithProxy {
    pub amount: PU256,
    pub receiver: H160,
    // If proxy doesn't have code it will still be used as
    // ticket owner.
    pub proxy: H160,
    pub ticket_hash: H256,
    pub inbox_level: u32,
    pub inbox_msg_id: u32,
}

impl Encodable for FaDepositWithProxy {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        s.begin_list(6);
        s.append(&self.amount);
        s.append(&self.receiver);
        s.append(&self.proxy);
        s.append(&self.ticket_hash);
        s.append(&self.inbox_level);
        s.append(&self.inbox_msg_id);
    }
}

impl Decodable for FaDepositWithProxy {
    fn decode(rlp: &Rlp) -> Result<Self, DecoderError> {
        Ok(FaDepositWithProxy {
            amount: rlp.val_at(0)?,
            receiver: rlp.val_at(1)?,
            proxy: rlp.val_at(2)?,
            ticket_hash: rlp.val_at(3)?,
            inbox_level: rlp.val_at(4)?,
            inbox_msg_id: rlp.val_at(5)?,
        })
    }
}

impl FaDepositWithProxy {
    pub fn from_raw(raw_deposit: Vec<u8>) -> Result<Self, Error> {
        FaDepositWithProxy::decode(&Rlp::new(&raw_deposit)).map_err(custom)
    }
}
