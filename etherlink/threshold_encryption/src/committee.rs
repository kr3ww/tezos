// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Attestation committee.
//!
//! This structure is stored in the kernel storage and is used to verify blueprint
//! attestations provided by keyholders. It is also used by the sequencer to check the
//! attestations before including them in the blueprint.
//!
//! A certain committee is expected to be actual for a particular epoch, that in its
//! turn tied to a specified L1 block range. That way we can enable rotation of keyholders
//! as well as their keys.
//!
//! Any changes to the committee can be done with the kernel upgrade through the
//! L1 governance vote. That is, bakers select committee members, attestation quorum, and
//! make sure the kernel upgrade reflecting that changes is applied.

use primitive_types::H160;
use rlp::{RlpDecodable, RlpEncodable};
use serde::{Deserialize, Serialize};

#[derive(Debug, Serialize, Deserialize, RlpEncodable, RlpDecodable)]
pub struct Committee {
    pub attestation_quorum: u8,
    pub decryption_threshold: u8,
    pub authorities: Vec<H160>,
}

impl Committee {
    pub fn num_dsh_combinations(&self) -> u64 {
        let n = self.authorities.len() as u64;
        let k = self.decryption_threshold as u64;
        debug_assert!(k < n);
        (1..n).product::<u64>() / ((1..k).product::<u64>() * (1..n - k).product::<u64>())
    }

    pub fn size(&self) -> usize {
        self.authorities.len()
    }

    pub fn quorum(&self) -> usize {
        self.attestation_quorum as usize
    }

    pub fn threshold(&self) -> usize {
        self.decryption_threshold as usize
    }
}
