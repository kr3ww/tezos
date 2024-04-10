// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use primitive_types::H256;
use rlp::{RlpDecodable, RlpEncodable};

use crate::{
    attestation::{Attestation, DigestMap},
    symmetric_key::SymmetricKey,
};

#[derive(Debug, RlpEncodable, RlpDecodable)]
pub struct QuorumCertificate {
    pub attestations: Vec<Attestation>,
    pub payload_hash: H256,
    pub prev_payload_hash: H256,
    pub precombined_keys: DigestMap<SymmetricKey>,
}
