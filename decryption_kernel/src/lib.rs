// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Threshold encryption primitives.

pub mod ciphertext;
pub mod decryption_share;
pub mod encrypted_payload;
pub mod encrypted_transaction;
pub mod error;
pub mod helpers;
pub mod host_function;
pub mod key_shares;

extern crate alloc;

use tezos_smart_rollup::{kernel_entry, prelude::*};

use crate::ciphertext::Ciphertext;
use crate::decryption_share::DecryptionShare;
use blstrs::G1Affine;

pub fn entry(_host: &mut impl Runtime) {
    for _ in 0..1 {
        //// verify decryption share
        let ct = Ciphertext {
            payload_hash: [
                1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
                1, 1, 1, 1,
            ],
            encrypted_key: [
                13, 115, 66, 65, 174, 161, 103, 158, 188, 225, 108, 178, 84, 181, 212, 13, 24, 51,
                63, 22, 116, 186, 252, 10, 115, 195, 149, 227, 45, 120, 85, 178,
            ],
            key_hash: [
                41, 13, 236, 217, 84, 139, 98, 168, 214, 3, 69, 169, 136, 56, 111, 200, 75, 166,
                188, 149, 72, 64, 8, 246, 54, 47, 147, 22, 14, 243, 229, 99,
            ],
            u_nonce: [
                135, 231, 245, 27, 150, 22, 13, 132, 108, 204, 144, 234, 8, 146, 213, 94, 149, 82,
                116, 27, 108, 197, 173, 51, 238, 115, 8, 77, 248, 29, 178, 247, 3, 251, 141, 245,
                87, 123, 251, 214, 37, 217, 76, 163, 57, 123, 41, 49,
            ],
            w_sig: [
                184, 199, 77, 224, 129, 148, 87, 131, 168, 88, 89, 63, 197, 120, 42, 186, 99, 7,
                168, 68, 61, 2, 251, 36, 35, 229, 168, 127, 97, 219, 225, 214, 19, 131, 14, 96, 33,
                213, 93, 82, 151, 23, 214, 124, 205, 125, 158, 180, 22, 58, 110, 110, 21, 116, 218,
                25, 90, 184, 61, 238, 179, 190, 16, 114, 21, 149, 153, 224, 75, 138, 220, 55, 86,
                17, 235, 10, 16, 109, 251, 85, 171, 6, 8, 236, 156, 21, 182, 63, 38, 236, 12, 65,
                174, 154, 162, 27,
            ],
        };

        // without host function
        // let _ = ct.verify_decode().unwrap();

        // with host function
        let _ = ct.verify_decode_with_host_function().unwrap();

        //// combine key shares
        // let decryption_shares_compressed: [[u8; 48]; 4] = [
        //     [
        //         175, 9, 4, 135, 178, 152, 223, 251, 73, 32, 192, 228, 207, 140, 140, 150, 191, 154,
        //         81, 239, 127, 221, 16, 140, 123, 128, 207, 60, 84, 62, 141, 95, 121, 207, 187, 74,
        //         163, 225, 147, 111, 231, 201, 120, 253, 228, 162, 111, 186,
        //     ],
        //     [
        //         180, 190, 255, 71, 199, 173, 192, 76, 248, 233, 158, 33, 236, 217, 119, 122, 205,
        //         118, 214, 150, 100, 244, 18, 147, 64, 42, 115, 238, 212, 14, 145, 215, 176, 186,
        //         188, 133, 127, 234, 234, 232, 180, 220, 9, 228, 51, 131, 63, 55,
        //     ],
        //     [
        //         134, 24, 237, 121, 70, 178, 122, 4, 43, 176, 10, 15, 5, 113, 19, 231, 203, 30, 163,
        //         99, 175, 176, 66, 147, 185, 104, 20, 227, 90, 203, 77, 92, 106, 60, 137, 78, 103,
        //         18, 133, 9, 194, 204, 91, 168, 235, 187, 168, 15,
        //     ],
        //     [
        //         128, 248, 172, 190, 114, 12, 40, 10, 237, 210, 77, 18, 254, 76, 6, 183, 203, 141,
        //         221, 137, 105, 107, 186, 194, 27, 43, 235, 176, 18, 219, 148, 161, 251, 177, 7, 82,
        //         9, 70, 250, 202, 159, 22, 210, 78, 70, 155, 8, 214,
        //     ],
        // ];

        // let shares: Vec<(u8, G1Affine)> = decryption_shares_compressed
        //     .iter()
        //     .enumerate()
        //     .map(|(i, s)| (i as u8, G1Affine::from_compressed(s).unwrap()))
        //     .collect();

        // let _res = DecryptionShare::combine(&shares).unwrap();
    }
}

// Registers our `entry` function as the `kernel_run` function in the WASM output.
kernel_entry!(entry);
