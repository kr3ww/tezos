// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use rlp::{Decodable, Encodable};
use tezos_data_encoding::{enc::BinWriter, nom::NomReader};

#[derive(PartialEq, Debug, Clone, BinWriter, NomReader)]
#[encoding(tags = "u8")]
pub enum Protocol {
    #[encoding(tag = 23)]
    S023,
    #[encoding(tag = 24)]
    T024,
}

pub const TARGET_TEZOS_PROTOCOL: Protocol = Protocol::S023;

impl Encodable for Protocol {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        match self {
            Self::S023 => {
                s.append(&23u8);
            }
            Self::T024 => {
                s.append(&24u8);
            }
        }
    }
}

impl Decodable for Protocol {
    fn decode(rlp: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        let proto: u8 = rlp.as_val()?;
        match proto {
            23u8 => Ok(Self::S023),
            24u8 => Ok(Self::T024),
            _ => Err(rlp::DecoderError::Custom("Unrecognized protocol number")),
        }
    }
}
