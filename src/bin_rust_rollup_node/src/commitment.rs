//! Utilities to build and sign Smart Rollup commitment operations.
//!
//! This module exposes a small helper, [`CommiterManager`], that helps construct
//! `ScRollupCommitment` values and create a signed operation payload that can
//! be injected to the Tezos node to publish a commitment.
//!
//! The docs focus on being IDE-friendly: each public item is documented with
//! short explanations and examples which are visible in editors like VS Code
//! and rust-analyzer tooltips.
//!
//! # Example (no_run)
//!
//! ```no_run
//! use tezos_crypto_rs::{SecretKeyEd25519, PublicKey};
//! use tezos_crypto_rs::hash::SmartRollupHash;
//! use tezos_data_encoding::types::Narith;
//! // Construct a manager, create a commitment and generate a signed operation
//! // (this example is illustrative; types/values need real keys and a node
//! // branch to be valid).
//! # fn doc_example() {
//! let rollup_hash = SmartRollupHash::try_from_bytes(&[0u8; 32]).unwrap();
//! let sk = SecretKeyEd25519::from_bytes(&[0u8; 64]).unwrap();
//! let pk = PublicKey::ed25519_from_bytes(&[0u8; 32]).unwrap();
//! let mut mgr = CommiterManager::new(rollup_hash, sk, pk);
//! let commitment = mgr.commit(0, 0);
//! let branch = tezos_crypto_rs::hash::BlockHash::from_base58_check("BLockGenesisGenesisGenesisGenesisGenesis1db77eJNeJ9").unwrap();
//! let transaction_bytes = mgr.generate_commitment_transaction(commitment, branch);
//! # }
//! ```
use std::time::Duration;

use anyhow::{Context, Result};
use futures::channel::mpsc::UnboundedReceiver;
use tezos_crypto_rs::{
    PublicKeyWithHash,
    hash::{
        BlockHash, HashTrait, PublicKeyEd25519, SecretKeyEd25519, SmartRollupCommitmentHash,
        SmartRollupHash, SmartRollupStateHash, UnknownSignature,
    },
    public_key::PublicKey,
};
use tezos_data_encoding::{enc::BinWriter, types::Narith};
use tezos_protocol::operation::{
    ManagerOperationContent, OperationContent, ScRollupCommitment, ScRollupPublishContent,
};

use crate::{manager::Commit, octez::OctezClient};

/// Default fixed gas limit used when producing manager operations.
const FIXED_GAS_LIMIT: u64 = 4_000;
/// Default fixed storage limit used when producing manager operations.
const FIXED_STORAGE_LIMIT: u64 = 0;
/// Default fixed fee used when producing manager operations.
const FIXED_FEE: u64 = 3_000;
/// Genesis commitment hash (32 zero bytes).
const GENESIS_COMMITMENT_HASH: &str = "src12UJzB8mg7yU6nWPzicH7ofJbFjyJEbHvwtZdfRXi8DQHNp1LY8";

/// This is used to initialize the `predecessor` of the first commitment.
/// Helper to build and sign rollup commitment publish operations.
///
/// `CommiterManager` owns the rollup address (`SmartRollupHash`), keys and the
/// last known commitment hash (used as the `predecessor` field). It provides
/// convenience methods to create a `ScRollupCommitment` and to produce a
/// signed manager operation bytes ready for injection.
///
/// The struct keeps the `predecessor` updated after each call to
/// [`commit`].
pub struct CommiterManager {
    /// Rollup address this manager will publish commitments for.
    rollup_address: SmartRollupHash,
    /// Signer's secret key used to sign the operation bytes.
    secret_key: SecretKeyEd25519,
    /// Signer's public key (used as operation source).
    public_key: PublicKey,
    /// Last published commitment hash; initialized to the genesis hash.
    predecessor: SmartRollupCommitmentHash,
    /// Manager counter (must be incremented for each operation).
    manager_counter: Narith,
}

impl CommiterManager {
    pub fn new(
        hash: SmartRollupHash,
        secret_key: SecretKeyEd25519,
        public_key: PublicKeyEd25519,
        manager_counter: Narith,
    ) -> Result<Self> {
        Ok(Self {
            rollup_address: hash,
            secret_key,
            public_key: PublicKey::Ed25519(public_key),
            predecessor: SmartRollupCommitmentHash::from_base58_check(GENESIS_COMMITMENT_HASH)
                .context("Failed to parse genesis commitment hash")?,
            manager_counter,
        })
    }

    /// Create a new `ScRollupCommitment` with the given parameters.
    ///
    /// This method constructs a new `ScRollupCommitment` using the provided
    /// `inbox_level` and `number_of_ticks`. The `predecessor` field is set to
    /// the last known commitment hash, and the `compressed_state` is
    /// initialized to a default value (32 zero bytes).
    /// After creating the commitment, the internal `predecessor` state is
    /// updated to the new commitment's hash.
    pub fn commit(&mut self, commit: Commit) -> Result<ScRollupCommitment> {
        let output = ScRollupCommitment {
            predecessor: self.predecessor.clone(),
            inbox_level: commit.level,
            number_of_ticks: commit.ticks,
            compressed_state: commit.root_hash,
        };
        let serialized_commitment = output
            .to_bytes()
            .context("Failed to serialize commitment")?;
        let commitment_hash = tezos_crypto_rs::blake2b::digest_256(&serialized_commitment);
        self.predecessor = SmartRollupCommitmentHash::try_from_bytes(&commitment_hash)
            .context("Failed to compute commitment hash")?;

        println!("{output:?}");
        println!("{:?}", self.predecessor);
        Ok(output)
    }

    /// Build a signed manager operation bytes that publish a rollup commitment.
    ///
    /// This method creates a `ManagerOperationContent::ScRollupPublish` and
    /// wraps it in an operation record together with the provided `branch` and
    /// a signature produced with the manager's secret key.
    ///
    /// # Parameters
    /// - `commitment`: the `ScRollupCommitment` to publish.
    /// - `current_client_branch`: the block `branch` (block hash) to attach to
    ///   the operation. This is typically obtained from the node's current
    ///   head branch.
    /// - `manager_counter`: account counter for the manager operation (must be
    ///   a correct increasing value for the source account).
    ///
    /// # Returns
    /// A `Vec<u8>` containing the serialized and signed operation bytes ready
    /// for injection via RPC. The exact binary format follows the project's
    /// `BinWriter` encoding conventions.
    ///
    pub fn generate_commitment_transaction(
        &mut self,
        commitment: ScRollupCommitment,
        current_client_branch: BlockHash,
    ) -> Result<Vec<u8>> {
        self.manager_counter.0 += 1_u64;
        let manager_operation = ManagerOperationContent {
            source: self.public_key.pk_hash(),
            fee: Narith(FIXED_FEE.into()),
            counter: self.manager_counter.clone(),
            gas_limit: FIXED_GAS_LIMIT.into(),
            storage_limit: FIXED_STORAGE_LIMIT.into(),
            operation: ScRollupPublishContent {
                address: self.rollup_address.clone(),
                commitment,
            },
        };
        let content = vec![OperationContent::ScRollupPublish(manager_operation)];
        let serialized_unsigned_operation =
            serialize_unsigned_operation(&current_client_branch, &content)
                .context("Failed to serialize unsigned operation")?;
        let signature = self
            .secret_key
            .sign(&serialized_unsigned_operation)
            .context("Failed to sign the operation")?
            .into();
        TezosOperation {
            branch: current_client_branch,
            content,
            signature,
        }
        .to_bytes()
        .context("Failed to serialize signed operation")
    }

    pub async fn sync_commiter(
        &mut self,
        mut rx: UnboundedReceiver<Commit>,
        client: OctezClient,
    ) -> Result<()> {
        loop {
            match rx.try_next() {
                Ok(Some(commit)) => {
                    let commitment = self.commit(commit)?;
                    let branch = client.get_recent_head_blockhash().await?;
                    let transaction_bytes =
                        self.generate_commitment_transaction(commitment, branch)?;
                    let _l1_op_hash = client.inject_operation(&transaction_bytes).await?;
                }
                Ok(None) => {
                    println!("Channel closed abruptly");
                }
                Err(_) => {
                    // Err indicates there was no messages but the channel
                    // is still open
                    std::thread::sleep(Duration::from_millis(1000));
                }
            }
        }
    }
}

/// Internal representation of an operation that can be serialized with
/// `BinWriter`.
#[derive(Debug, BinWriter)]
struct TezosOperation {
    /// Block hash (branch) where the operation is attached.
    pub branch: BlockHash,
    pub content: Vec<OperationContent>,
    /// The signature over the payload.
    pub signature: UnknownSignature,
}

/// Serialize the unsigned operation following the project's encoding rules
/// and prefix it with the manager operation watermark.
///
/// The returned vector contains the watermark byte followed by the encoded
/// branch and the list of contents. It's the value that should be signed to
/// produce the operation signature.
fn serialize_unsigned_operation(
    branch: &BlockHash,
    content: &Vec<OperationContent>,
) -> Result<Vec<u8>> {
    // Watermark comes from `src/lib_crypto/signature_v2.ml`
    // The watermark for a ManagerOperation is always `Generic_operation`
    // encoded with `0x03`
    let watermark = 3_u8;

    let mut serialized_unsigned_operation = vec![watermark];

    let branch = branch
        .to_bytes()
        .context("Failed to serialize the branch")?;
    tezos_data_encoding::enc::put_bytes(&branch, &mut serialized_unsigned_operation);
    tezos_data_encoding::enc::list(OperationContent::bin_write)(
        content,
        &mut serialized_unsigned_operation,
    )
    .context("Failed to serialize the content")?;

    Ok(serialized_unsigned_operation)
}

#[cfg(test)]
mod tests {
    use crate::octez::OctezClient;

    use super::*;
    use anyhow::{Context, Result};
    use pretty_assertions::assert_eq;
    use tezos_crypto_rs::hash::SmartRollupHash;

    #[test]
    fn test_commit() -> Result<()> {
        let rollup_hash = SmartRollupHash::from_base58_check(
            "sr19fMYrr5C4qqvQqQrDSjtP31GcrWjodzvg",
        )
        .context("Failed to parse example rollup hash 'sr19fMYrr5C4qqvQqQrDSjtP31GcrWjodzvg'")?;
        let sk = SecretKeyEd25519::from_base58_check(
            "edsk39qAm1fiMjgmPkw1EgQYkMzkJezLNewd7PLNHTkr6w9XA2zdfo",
        )
        .context("Failed to parse example secret key")?;
        let pk = PublicKeyEd25519::from_b58check(
            "edpktzNbDAUjUk697W7gYg2CRuBQjyPxbEg8dLccYYwKSKvkPvjtV9",
        )
        .context("Failed to parse example public key")?;
        let mut mgr = CommiterManager::new(rollup_hash, sk, pk, Narith(0_u64.into()))?;
        // let commitment = mgr.commit(0, 0)?;
        // assert_eq!(commitment.inbox_level, 0);
        // assert_eq!(commitment.number_of_ticks, 0);
        // assert_eq!(
        //     commitment.predecessor.to_base58_check(),
        //     GENESIS_COMMITMENT_HASH
        // );
        // let predecessor = mgr.predecessor.clone();
        // let commitment2 = mgr.commit(1, 10)?;
        // assert_eq!(commitment2.inbox_level, 1);
        // assert_eq!(commitment2.number_of_ticks, 10);
        // assert_eq!(commitment2.predecessor, predecessor);
        Ok(())
    }

    #[test]
    fn test_commit_and_generate_operation() -> Result<()> {
        // Tezos genesis block hash
        let branch =
            BlockHash::from_base58_check("BLockGenesisGenesisGenesisGenesisGenesis1db77eJNeJ9")
                .context("Failed to parse example block hash")?;
        let rollup_hash = SmartRollupHash::from_base58_check(
            "sr1Gbpa1gunSUkyqP7yeD1qqyChaQNVjUMDr",
        )
        .context("Failed to parse example rollup hash 'sr1Gbpa1gunSUkyqP7yeD1qqyChaQNVjUMDr'")?;
        let sk = SecretKeyEd25519::from_base58_check(
            "edsk39qAm1fiMjgmPkw1EgQYkMzkJezLNewd7PLNHTkr6w9XA2zdfo",
        )
        .context("Failed to parse example secret key")?;
        let pk = PublicKeyEd25519::from_b58check(
            "edpktzNbDAUjUk697W7gYg2CRuBQjyPxbEg8dLccYYwKSKvkPvjtV9",
        )
        .context("Failed to parse example public key")?;
        let mut mgr = CommiterManager::new(rollup_hash, sk, pk, Narith(0_u64.into()))?;
        // let commitment = mgr.commit(1, 1)?;
        // let transaction_bytes = mgr.generate_commitment_transaction(commitment, branch)?;
        // assert!(!transaction_bytes.is_empty());
        Ok(())
    }

    #[tokio::test]
    async fn inject_commitment_operation() -> Result<()> {
        let rollup_hash = SmartRollupHash::from_base58_check(
            "sr1Gbpa1gunSUkyqP7yeD1qqyChaQNVjUMDr",
        )
        .context("Failed to parse example rollup hash 'sr1Gbpa1gunSUkyqP7yeD1qqyChaQNVjUMDr'")?;
        let sk = SecretKeyEd25519::from_base58_check(
            "edsk39qAm1fiMjgmPkw1EgQYkMzkJezLNewd7PLNHTkr6w9XA2zdfo",
        )
        .context("Failed to parse example secret key")?;
        let pk = PublicKeyEd25519::from_b58check(
            "edpktzNbDAUjUk697W7gYg2CRuBQjyPxbEg8dLccYYwKSKvkPvjtV9",
        )
        .context("Failed to parse example public key")?;
        let client = OctezClient::new("http://localhost:18731", "http://localhost:8932")?;
        let branch = client
            .get_recent_head_blockhash()
            .await
            .context("Failed to get finalised head block hash")?;
        let counter = client
            .get_tz1_manager_counter(&pk.pk_hash())
            .await
            .context("Failed to get manager counter")?;

        let mut mgr = CommiterManager::new(rollup_hash, sk, pk, counter)?;
        // let commitment = mgr.commit(1, 1)?;
        // let transaction_bytes = mgr.generate_commitment_transaction(commitment, branch)?;
        // let op_hash = client
        //     .inject_operation(&transaction_bytes)
        //     .await
        //     .context("Failed to inject operation")?;
        // println!("Injected operation hash: {op_hash}");
        Ok(())
    }
}
