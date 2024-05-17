// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

//! Attestation committee.
//!
//! Attestation committee is a list of EVM addresses of keyholders (aka authorities)
//! eligible to produce blueprint attestations.
//! Based on the committee size we can derive quorum level -
//! minimum necessary number of valid attestations to consider a particular blueprint valid.
//!
//! Committee structure is stored in the kernel storage and is used to verify blueprint
//! attestations provided by keyholders. It is also used by the sequencer to check the
//! attestations before including them in the blueprint.
//!
//! A certain committee is expected to be actual for a particular epoch, that begins at
//! a certain L1 block and lasts until the next one is announced.
//! That way we can enable rotation of keyholders as well as their keys.
//!
//! Any changes to the committee can be done with the kernel upgrade through the
//! L1 governance vote. That is, bakers select committee members, attestation quorum, and
//! make sure the kernel upgrade reflecting that changes is applied.

use std::collections::HashSet;

use primitive_types::{H160, H256};
use rlp::{RlpDecodable, RlpEncodable};
use tezos_smart_rollup::host::Runtime;

use crate::{
    attestation::{public_key_to_h160, Attestation},
    error::Error,
    storage::{read_committee, read_epoch_info, read_l1_level},
};

/// Attestation committees are stored by epoch ID which is the first L1 block level when
/// this committee comes into force.
/// It is the responsibility of the upgrade/migration logic to maintain this mapping and
/// to do the garbage collection.
#[derive(Debug, PartialEq, Eq, RlpEncodable, RlpDecodable)]
pub struct Committee {
    /// List of EVM addresses of active keyholders (authorities).
    /// NOTE that the index DOES matter and it is used to identify particular authority.
    pub authorities: Vec<H160>,
}

/// Epoch info contains the pointers (L1 block levels) to the recent committee versions,
/// that has to be used depending on the current L1 level.
/// Epoch info is updated upon first committee election and on every subsequent amendment.
#[derive(Debug, PartialEq, Eq, RlpEncodable, RlpDecodable)]
pub struct EpochInfo {
    /// L1 block level at which the most recently defined epoch begins (can be in the future).
    /// If current level is more or equal this value, use it to retrieve the actual committee.
    pub next_epoch_id: u32,
    /// L1 block level at which the previous epoch began.
    /// If the current level is still less than the next epoch level, use this epoch to fetch the committee.
    /// Zero id points to the "genesis" committee which is an empty list.
    pub prev_epoch_id: u32,
}

#[derive(Debug, thiserror::Error)]
pub enum AttestationError {
    #[error("Not enough attestations, got {0} but {1} required")]
    QuorumNotMet(usize, usize),
    #[error("Attestation #{0} is invalid")]
    AttestationInvalid(libsecp256k1::Error),
    #[error("Attestation produced by an account {0} not from the committee")]
    AuthorityUnknown(H160),
    #[error("Authority {0} attested twice")]
    DoubleAttestation(H160),
}

impl Committee {
    pub fn verify(
        &self,
        attestations: &[Attestation],
        payload_digest: &H256,
    ) -> Result<(), AttestationError> {
        if attestations.len() != self.quorum() {
            return Err(AttestationError::QuorumNotMet(
                attestations.len(),
                self.quorum(),
            ));
        }

        let mut signed_authorities = HashSet::new();
        for attestation in attestations.iter() {
            let public_key = attestation
                .recover_pubkey(&payload_digest)
                .map_err(AttestationError::AttestationInvalid)?;
            let authority = public_key_to_h160(&public_key);

            if !self.authorities.contains(&authority) {
                return Err(AttestationError::AuthorityUnknown(authority));
            }
            if signed_authorities.contains(&authority) {
                return Err(AttestationError::DoubleAttestation(authority));
            }
            signed_authorities.insert(authority);
        }

        Ok(())
    }

    /// Minimum number of valid attestations to consider a particular blueprint valid
    pub fn quorum(&self) -> usize {
        // Total number of nodes is committee (keyhodlers) size + 1 (sequencer) = 4f
        // Attestation quorum is 3f - 1
        // Learn the rationale behind: https://hackmd.io/jqPJdBzTRIGMXQg86s4LkA
        self.authorities.len() - (self.authorities.len() + 1) / 4
    }
}

/// Try to load the relevant committee based on the current L1 block level.
/// Returns none only in case the committee is not initialized yet (prior to blueprints V1).
pub fn load_committee<Host: Runtime>(host: &Host) -> Result<Option<Committee>, Error> {
    if let Some(epoch_info) = read_epoch_info(host)? {
        let l1_level = read_l1_level(host)?;
        let epoch_id = if l1_level >= epoch_info.next_epoch_id {
            epoch_info.next_epoch_id
        } else {
            epoch_info.prev_epoch_id
        };
        Ok(Some(read_committee(host, epoch_id)?))
    } else {
        Ok(None)
    }
}

#[cfg(test)]
mod tests {
    use primitive_types::{H160, H256};
    use rlp::Encodable;

    use crate::{
        attestation::{public_key_to_h160, Attestation},
        committee::Committee,
    };

    #[test]
    fn test_verification() {
        let secret_key = libsecp256k1::SecretKey::parse(&[1u8; 32]).unwrap();
        let public_key = libsecp256k1::PublicKey::from_secret_key(&secret_key);
        let authority = public_key_to_h160(&public_key);
        let committee = Committee {
            authorities: vec![authority],
        };
        let payload_hash = H256([2u8; 32]);
        let attestation = Attestation::create(&payload_hash, &secret_key);
        assert!(committee.verify(&[attestation], &payload_hash).is_ok());
    }

    #[test]
    fn test_committee_codec() {
        let committee = Committee {
            authorities: vec![H160::zero(), H160([1u8; 20])],
        };
        let encoded = committee.rlp_bytes().to_vec();
        let decoded: Committee = rlp::decode(&encoded).unwrap();
        assert_eq!(decoded, committee);
    }

    #[test]
    fn test_committee_quorum() {
        assert_eq!(
            Committee {
                authorities: vec![H160::zero()]
            }
            .quorum(),
            1
        );
        assert_eq!(
            Committee {
                authorities: vec![H160::zero(); 7]
            }
            .quorum(),
            5
        );
    }
}
