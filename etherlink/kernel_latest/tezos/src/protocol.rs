// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use tezos_data_encoding::enc::BinWriter;

#[derive(PartialEq, Debug, BinWriter)]
#[encoding(tags = "u8")]
pub enum Protocol {
    #[encoding(tag = 23)]
    S023,
    #[encoding(tag = 24)]
    T024,
}

pub const TARGET_TEZOS_PROTOCOL: Protocol = Protocol::S023;
