// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use tezos_data_encoding_derive::{BinWriter, HasEncoding, NomReader};

struct Intermediate(u16);

#[derive(HasEncoding, NomReader, BinWriter)]
struct S {
    #[encoding(try_conv = "Intermediate")]
    value: u16,
    other: u8,
}
