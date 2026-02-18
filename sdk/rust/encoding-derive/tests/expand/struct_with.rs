// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use tezos_data_encoding_derive::{BinWriter, HasEncoding, NomReader};

mod u32_custom {
    pub fn bin_write(value: &u32, out: &mut Vec<u8>) -> tezos_data_encoding::enc::BinResult {
        let _ = value;
        let _ = out;
        Ok(())
    }

    pub fn nom_read(input: &[u8]) -> tezos_data_encoding::nom::NomResult<u32> {
        Ok((input, 0))
    }
}

#[derive(HasEncoding, NomReader, BinWriter)]
struct S {
    #[encoding(with = "u32_custom")]
    value: u32,
    other: u8,
}
