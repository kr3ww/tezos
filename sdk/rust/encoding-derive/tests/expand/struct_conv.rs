// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use tezos_data_encoding_derive::{BinWriter, HasEncoding, NomReader};

struct Intermediate(u16);

#[derive(HasEncoding, NomReader, BinWriter)]
struct S {
    #[encoding(conv = "Intermediate")]
    value: u16,
    other: u8,
}
