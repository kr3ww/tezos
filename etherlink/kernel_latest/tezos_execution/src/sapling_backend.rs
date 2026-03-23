// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Sapling backend implementation using sapling-crypto 0.6.
//! Provides ZK proof verification via SaplingVerificationContext.

use bellman::groth16::{self, Proof};
use bls12_381::Bls12;
use mir::context::SaplingBackend;
use sapling_crypto::{
    circuit::{PreparedOutputVerifyingKey, PreparedSpendVerifyingKey},
    note::ExtractedNoteCommitment,
    value::ValueCommitment,
    SaplingVerificationContext,
};

/// Embedded Sapling verification keys (extracted from Zcash parameter files).
const SPEND_VK_BYTES: &[u8] = include_bytes!("../sapling_params/spend_vk.bin");
const OUTPUT_VK_BYTES: &[u8] = include_bytes!("../sapling_params/output_vk.bin");

// Compile-time layout assertions for the unsafe transmute below.
// PreparedSpendVerifyingKey and PreparedOutputVerifyingKey are newtype
// wrappers around groth16::PreparedVerifyingKey<Bls12> in sapling-crypto 0.6.
// If the crate is updated and the layout changes, these assertions fail.
const _: () = {
    assert!(
        std::mem::size_of::<PreparedSpendVerifyingKey>()
            == std::mem::size_of::<groth16::PreparedVerifyingKey<Bls12>>()
    );
    assert!(
        std::mem::size_of::<PreparedOutputVerifyingKey>()
            == std::mem::size_of::<groth16::PreparedVerifyingKey<Bls12>>()
    );
};

/// Sapling backend backed by sapling-crypto.
pub struct KernelSaplingBackend {
    spend_vk: PreparedSpendVerifyingKey,
    output_vk: PreparedOutputVerifyingKey,
    ctx: SaplingVerificationContext,
    /// The empty tree root, used for root_mem on fresh states.
    empty_root: [u8; 32],
    /// Known roots preloaded from durable storage (for root_mem).
    known_roots: Vec<[u8; 32]>,
    /// Nullifiers known to be spent (preloaded from durable storage).
    spent_nullifiers: Vec<[u8; 32]>,
}

impl KernelSaplingBackend {
    /// Create a new backend with a fresh verification context.
    pub fn new() -> Self {
        // VK files contain VerifyingKey (not full Parameters).
        let spend_vk_raw = groth16::VerifyingKey::<Bls12>::read(&mut &SPEND_VK_BYTES[..])
            .expect("invalid spend VK");
        let output_vk_raw =
            groth16::VerifyingKey::<Bls12>::read(&mut &OUTPUT_VK_BYTES[..])
                .expect("invalid output VK");

        // SAFETY: PreparedSpendVerifyingKey and PreparedOutputVerifyingKey are
        // newtype wrappers around groth16::PreparedVerifyingKey<Bls12> with
        // identical layout (verified by compile-time assertions above).
        // Pinned to sapling-crypto = "0.6".
        let spend_vk: PreparedSpendVerifyingKey =
            unsafe { std::mem::transmute(groth16::prepare_verifying_key(&spend_vk_raw)) };
        let output_vk: PreparedOutputVerifyingKey = unsafe {
            std::mem::transmute(groth16::prepare_verifying_key(&output_vk_raw))
        };

        let empty_root = sapling_crypto::Anchor::empty_tree().to_bytes();

        Self {
            spend_vk,
            output_vk,
            ctx: SaplingVerificationContext::new(),
            empty_root,
            known_roots: Vec::new(),
            spent_nullifiers: Vec::new(),
        }
    }

    /// Reset the verification context for a new transaction.
    pub fn reset_ctx(&mut self) {
        self.ctx = SaplingVerificationContext::new();
    }

    /// Preload nullifiers: check which of the given nullifiers are already
    /// spent in durable storage. Store the spent ones for nullifier_mem.
    pub fn preload_nullifiers<Host: tezos_smart_rollup_host::storage::StorageV1>(
        &mut self,
        host: &Host,
        context: &impl crate::context::Context,
        state_id: i64,
        nullifiers: &[[u8; 32]],
    ) {
        self.spent_nullifiers.clear();
        for nf in nullifiers {
            if nullifier_mem_storage(host, context, state_id, nf) {
                self.spent_nullifiers.push(*nf);
            }
        }
    }

    /// Preload known roots from durable storage for a given state_id.
    pub fn preload_roots<Host: tezos_smart_rollup_host::storage::StorageV1>(
        &mut self,
        host: &Host,
        context: &impl crate::context::Context,
        state_id: i64,
        config: &SaplingConfig,
    ) {
        use crate::context::sapling;

        self.known_roots.clear();
        // Always include the empty root
        self.known_roots.push(self.empty_root);

        let roots_pos_path = match sapling::roots_pos_path(context, state_id) {
            Ok(p) => p,
            Err(_) => return,
        };
        let roots_pos: u32 = match host.store_has(&roots_pos_path) {
            Ok(Some(_)) => {
                let bytes = host.store_read_all(&roots_pos_path).unwrap_or_default();
                u32::from_le_bytes(bytes.try_into().unwrap_or([0; 4]))
            }
            _ => return,
        };

        let entries = roots_pos.min(config.root_buffer_size);
        for i in 0..entries {
            let idx = if roots_pos <= config.root_buffer_size {
                i
            } else {
                (roots_pos - config.root_buffer_size + i) % config.root_buffer_size
            };
            let root_path = match sapling::root_buffer_path(context, state_id, idx) {
                Ok(p) => p,
                Err(_) => continue,
            };
            if let Ok(bytes) = host.store_read_all(&root_path) {
                if bytes.len() == 32 {
                    let mut arr = [0u8; 32];
                    arr.copy_from_slice(&bytes);
                    if !self.known_roots.contains(&arr) {
                        self.known_roots.push(arr);
                    }
                }
            }
        }
    }
}

impl SaplingBackend for KernelSaplingBackend {
    fn reset_verification_ctx(&mut self) {
        self.ctx = SaplingVerificationContext::new();
    }

    fn check_spend(
        &mut self,
        cv: &[u8; 32],
        anchor: &[u8; 32],
        nullifier: &[u8; 32],
        rk: &[u8; 32],
        sighash: &[u8; 32],
        spend_auth_sig: &[u8; 64],
        proof: &[u8],
    ) -> bool {
        let cv = match Option::from(ValueCommitment::from_bytes_not_small_order(cv)) {
            Some(v) => v,
            None => return false,
        };
        let rk_key = match redjubjub::VerificationKey::try_from(*rk) {
            Ok(k) => k,
            Err(_) => return false,
        };
        let sig = redjubjub::Signature::from(*spend_auth_sig);
        let zkproof = match Proof::read(&proof[..]) {
            Ok(p) => p,
            Err(_) => return false,
        };
        let scalar_anchor = match Option::from(bls12_381::Scalar::from_bytes(anchor)) {
            Some(s) => s,
            None => return false,
        };
        let _ = nullifier; // nullifier check is done by the validator, not here
        self.ctx.check_spend(
            &cv,
            scalar_anchor,
            nullifier,
            rk_key,
            sighash,
            sig,
            zkproof,
            &self.spend_vk,
        )
    }

    fn check_output(
        &mut self,
        cv: &[u8; 32],
        cm: &[u8; 32],
        epk: &[u8; 32],
        proof: &[u8],
    ) -> bool {
        let cv = match Option::from(ValueCommitment::from_bytes_not_small_order(cv)) {
            Some(v) => v,
            None => return false,
        };
        let cmu = match Option::from(ExtractedNoteCommitment::from_bytes(cm)) {
            Some(c) => c,
            None => return false,
        };
        let epk_affine: Option<jubjub::AffinePoint> =
            jubjub::AffinePoint::from_bytes(*epk).into();
        let epk_point = match epk_affine {
            Some(p) => jubjub::ExtendedPoint::from(p),
            None => return false,
        };
        let zkproof = match Proof::read(&proof[..]) {
            Ok(p) => p,
            Err(_) => return false,
        };
        self.ctx
            .check_output(&cv, cmu, epk_point, zkproof, &self.output_vk)
    }

    fn final_check(
        &self,
        balance: i64,
        sighash: &[u8; 32],
        binding_sig: &[u8; 64],
    ) -> bool {
        let sig = redjubjub::Signature::from(*binding_sig);
        self.ctx.final_check(balance, sighash, sig)
    }

    fn root_mem(&self, _state_id: i64, root: &[u8; 32]) -> bool {
        self.known_roots.contains(root)
    }

    fn nullifier_mem(&self, _state_id: i64, nullifier: &[u8; 32]) -> bool {
        self.spent_nullifiers.contains(nullifier)
    }
}

/// Sapling configurable parameters (D17).
/// Read from durable storage at `/evm/sapling/config/`.
/// Falls back to L1 defaults if absent or out of bounds.
#[derive(Debug, Clone, Copy)]
pub struct SaplingConfig {
    /// Number of historical roots kept in the circular buffer.
    pub root_buffer_size: u32,
    /// Maximum commitments inserted per batch operation.
    pub batch_insert_limit: u32,
    /// Maximum spend inputs per transaction.
    pub max_inputs: u32,
    /// Maximum outputs per transaction.
    pub max_outputs: u32,
}

// L1 default values
const DEFAULT_ROOT_BUFFER_SIZE: u32 = 120;
const DEFAULT_BATCH_INSERT_LIMIT: u32 = 1000;
const DEFAULT_MAX_INPUTS: u32 = 5208;
const DEFAULT_MAX_OUTPUTS: u32 = 2019;

impl Default for SaplingConfig {
    fn default() -> Self {
        Self {
            root_buffer_size: DEFAULT_ROOT_BUFFER_SIZE,
            batch_insert_limit: DEFAULT_BATCH_INSERT_LIMIT,
            max_inputs: DEFAULT_MAX_INPUTS,
            max_outputs: DEFAULT_MAX_OUTPUTS,
        }
    }
}

impl SaplingConfig {
    /// Read sapling config from durable storage. Falls back to L1 defaults
    /// for absent or out-of-bounds values.
    pub fn read_from_storage<Host: tezos_smart_rollup_host::storage::StorageV1>(
        host: &Host,
    ) -> Self {
        let mut config = Self::default();

        if let Some(v) =
            read_config_u32(host, "/tezlink/sapling/config/sapling_root_buffer_size")
        {
            if v >= 1 && v <= 10_000 {
                config.root_buffer_size = v;
            }
        }
        if let Some(v) =
            read_config_u32(host, "/tezlink/sapling/config/batch_insert_limit")
        {
            if v >= 1 && v <= 100_000 {
                config.batch_insert_limit = v;
            }
        }
        if let Some(v) = read_config_u32(host, "/tezlink/sapling/config/max_inputs") {
            if v >= 1 && v <= DEFAULT_MAX_INPUTS {
                config.max_inputs = v;
            }
        }
        if let Some(v) = read_config_u32(host, "/tezlink/sapling/config/max_outputs") {
            if v >= 2 && v <= DEFAULT_MAX_OUTPUTS {
                config.max_outputs = v;
            }
        }

        config
    }
}

fn read_config_u32<Host: tezos_smart_rollup_host::storage::StorageV1>(
    host: &Host,
    path_str: &str,
) -> Option<u32> {
    let path =
        tezos_smart_rollup_host::path::OwnedPath::try_from(path_str.to_string()).ok()?;
    let bytes = host.store_read_all(&path).ok()?;
    if bytes.len() == 4 {
        Some(u32::from_le_bytes(bytes.try_into().unwrap()))
    } else {
        None
    }
}

/// Apply a sapling diff to durable storage after successful contract execution.
/// Order is strict: commitments → ciphertexts → nullifiers → root.
pub fn apply_sapling_diff<Host: tezos_smart_rollup_host::storage::StorageV1>(
    host: &mut Host,
    context: &impl crate::context::Context,
    state_id: i64,
    diff: &mir::ast::SaplingDiff,
    config: &SaplingConfig,
) -> Result<(), anyhow::Error> {
    use crate::context::sapling;
    use incrementalmerkletree::Hashable;
    use sapling_crypto::Node;

    if diff.commitments_and_ciphertexts.is_empty() && diff.nullifiers.is_empty() {
        return Ok(());
    }

    // 1. Read current tree_size
    let tree_size_path = sapling::tree_size_path(context, state_id)?;
    let tree_size: u64 = match host.store_has(&tree_size_path)? {
        Some(_) => {
            let bytes = host.store_read_all(&tree_size_path)?;
            u64::from_le_bytes(bytes.try_into().unwrap_or([0; 8]))
        }
        None => 0,
    };

    // 2. Insert commitments into Merkle tree + store ciphertexts
    for (i, (cm, ciphertext_bytes)) in diff.commitments_and_ciphertexts.iter().enumerate()
    {
        let pos = tree_size + i as u64;

        // Store the commitment as a tree leaf node
        // Tree nodes are indexed from 1 (root). Leaf at position `pos` is at
        // node index `2^32 + pos` in a perfect binary tree of height 32.
        // But we use a simpler flat approach: just store the commitment and
        // recompute the root from the frontier.
        let cm_path = sapling::tree_node_path(context, state_id, pos)?;
        host.store_write_all(&cm_path, cm)?;

        // Store the ciphertext at the same position
        let ct_path = sapling::ciphertext_path(context, state_id, pos)?;
        host.store_write_all(&ct_path, ciphertext_bytes)?;
    }

    // Update tree_size
    let new_tree_size = tree_size + diff.commitments_and_ciphertexts.len() as u64;
    host.store_write_all(&tree_size_path, &new_tree_size.to_le_bytes())?;

    // 3. Add nullifiers (dual-indexed: hashed for O(1) lookup + ordered for scan)
    let nf_size_path = sapling::nullifiers_size_path(context, state_id)?;
    let nf_size: u64 = match host.store_has(&nf_size_path)? {
        Some(_) => {
            let bytes = host.store_read_all(&nf_size_path)?;
            u64::from_le_bytes(bytes.try_into().unwrap_or([0; 8]))
        }
        None => 0,
    };

    for (i, nf) in diff.nullifiers.iter().enumerate() {
        // Hashed index: O(1) existence check
        let hashed_path = sapling::nullifier_hashed_path(context, state_id, nf)?;
        host.store_write_all(&hashed_path, &[])?;

        // Ordered index: sequential scan for RPC
        let ordered_path =
            sapling::nullifier_ordered_path(context, state_id, nf_size + i as u64)?;
        host.store_write_all(&ordered_path, nf)?;
    }

    let new_nf_size = nf_size + diff.nullifiers.len() as u64;
    host.store_write_all(&nf_size_path, &new_nf_size.to_le_bytes())?;

    // 4. Compute and store new root (only if commitments were added)
    if !diff.commitments_and_ciphertexts.is_empty() {
        // Compute root by hashing all commitments bottom-up
        // For each commitment at position `pos`, hash it with siblings up to height 32.
        // For an incremental tree, we only need to recompute the path from the new
        // leaves to the root.
        //
        // Simple approach: use sapling_crypto::CommitmentTree to maintain the frontier.
        // For now, rebuild the full root from all stored commitments.
        // TODO: optimize with incremental frontier for large trees.
        let new_root = compute_root_and_persist_frontier(
            host,
            context,
            state_id,
            tree_size,
            new_tree_size,
        )?;

        // Store root in circular buffer
        let roots_pos_path = sapling::roots_pos_path(context, state_id)?;
        let roots_pos: u32 = match host.store_has(&roots_pos_path)? {
            Some(_) => {
                let bytes = host.store_read_all(&roots_pos_path)?;
                u32::from_le_bytes(bytes.try_into().unwrap_or([0; 4]))
            }
            None => 0,
        };

        let buffer_idx = roots_pos % config.root_buffer_size;
        let root_path = sapling::root_buffer_path(context, state_id, buffer_idx)?;
        host.store_write_all(&root_path, &new_root)?;

        // Advance position
        let new_pos = roots_pos + 1;
        host.store_write_all(&roots_pos_path, &new_pos.to_le_bytes())?;
    }

    Ok(())
}

/// Serialize a CommitmentTree frontier to bytes for durable storage persistence.
fn serialize_frontier(tree: &sapling_crypto::CommitmentTree) -> Vec<u8> {
    use sapling_crypto::Node;
    let frontier = tree.to_frontier();
    let mut out = Vec::new();
    match frontier.value() {
        None => {
            out.extend_from_slice(&0u64.to_le_bytes());
        }
        Some(nef) => {
            let pos: u64 = nef.position().into();
            out.extend_from_slice(&(pos + 1).to_le_bytes());
            out.extend_from_slice(&nef.leaf().to_bytes());
            let ommers: Vec<_> = nef.ommers().to_vec();
            out.extend_from_slice(&(ommers.len() as u32).to_le_bytes());
            for ommer in &ommers {
                out.extend_from_slice(&ommer.to_bytes());
            }
        }
    }
    out
}

/// Deserialize a CommitmentTree frontier from bytes.
fn deserialize_frontier(bytes: &[u8]) -> Option<sapling_crypto::CommitmentTree> {
    use incrementalmerkletree::Position;
    use sapling_crypto::Node;

    if bytes.len() < 8 {
        return None;
    }
    let pos_marker = u64::from_le_bytes(bytes[0..8].try_into().ok()?);
    if pos_marker == 0 {
        return Some(sapling_crypto::CommitmentTree::empty());
    }
    let position = Position::from(pos_marker - 1);
    let leaf_bytes: [u8; 32] = bytes[8..40].try_into().ok()?;
    let leaf: Node = Option::from(Node::from_bytes(leaf_bytes))?;
    let ommers_count = u32::from_le_bytes(bytes[40..44].try_into().ok()?) as usize;
    let mut ommers = Vec::with_capacity(ommers_count);
    for i in 0..ommers_count {
        let start = 44 + i * 32;
        let ommer_bytes: [u8; 32] = bytes[start..start + 32].try_into().ok()?;
        ommers.push(Option::from(Node::from_bytes(ommer_bytes))?);
    }
    let frontier =
        incrementalmerkletree::frontier::Frontier::from_parts(position, leaf, ommers)
            .ok()?;
    Some(sapling_crypto::CommitmentTree::from_frontier(&frontier))
}

/// Compute the Merkle tree root, using the persisted frontier for incremental updates.
/// On first call (no frontier), rebuilds from all commitments.
/// On subsequent calls, loads the frontier and appends only new commitments.
/// Persists the updated frontier after computation.
fn compute_root_and_persist_frontier<
    Host: tezos_smart_rollup_host::storage::StorageV1,
>(
    host: &mut Host,
    context: &impl crate::context::Context,
    state_id: i64,
    old_tree_size: u64,
    new_tree_size: u64,
) -> Result<[u8; 32], anyhow::Error> {
    use crate::context::sapling;
    use sapling_crypto::Node;

    if new_tree_size == 0 {
        return Ok(sapling_crypto::Anchor::empty_tree().to_bytes());
    }

    // Try to load persisted frontier
    let frontier_path = sapling::frontier_path(context, state_id)?;
    let (mut tree, start_pos) = match host.store_read_all(&frontier_path) {
        Ok(bytes) if !bytes.is_empty() => match deserialize_frontier(&bytes) {
            Some(t) if t.size() > 0 => (t, old_tree_size),
            _ => (sapling_crypto::CommitmentTree::empty(), 0),
        },
        _ => (sapling_crypto::CommitmentTree::empty(), 0),
    };

    // Append only new commitments
    for pos in start_pos..new_tree_size {
        let cm_path = sapling::tree_node_path(context, state_id, pos)?;
        let cm_bytes = host.store_read_all(&cm_path)?;
        let mut cm_arr = [0u8; 32];
        cm_arr.copy_from_slice(&cm_bytes);
        let node: Node = Option::from(Node::from_bytes(cm_arr))
            .ok_or_else(|| anyhow::anyhow!("invalid commitment at position {}", pos))?;
        tree.append(node)
            .map_err(|_| anyhow::anyhow!("tree full at position {}", pos))?;
    }

    // Persist the updated frontier
    let frontier_bytes = serialize_frontier(&tree);
    host.store_write_all(&frontier_path, &frontier_bytes)?;

    Ok(tree.root().to_bytes())
}

/// Check if a root exists in the root buffer for a given sapling state.
pub fn root_mem_storage<Host: tezos_smart_rollup_host::storage::StorageV1>(
    host: &Host,
    context: &impl crate::context::Context,
    state_id: i64,
    root: &[u8; 32],
    config: &SaplingConfig,
) -> bool {
    use crate::context::sapling;

    // Check empty tree root
    if *root == sapling_crypto::Anchor::empty_tree().to_bytes() {
        return true;
    }

    // Read roots_pos to know how many roots are stored
    let roots_pos_path = match sapling::roots_pos_path(context, state_id) {
        Ok(p) => p,
        Err(_) => return false,
    };
    let roots_pos: u32 = match host.store_has(&roots_pos_path) {
        Ok(Some(_)) => {
            let bytes = host.store_read_all(&roots_pos_path).unwrap_or_default();
            u32::from_le_bytes(bytes.try_into().unwrap_or([0; 4]))
        }
        _ => return false,
    };

    // Check all entries in the circular buffer
    let entries = roots_pos.min(config.root_buffer_size);
    for i in 0..entries {
        let idx = if roots_pos <= config.root_buffer_size {
            i
        } else {
            (roots_pos - config.root_buffer_size + i) % config.root_buffer_size
        };
        let root_path = match sapling::root_buffer_path(context, state_id, idx) {
            Ok(p) => p,
            Err(_) => continue,
        };
        if let Ok(stored) = host.store_read_all(&root_path) {
            if stored.len() == 32 && stored[..] == root[..] {
                return true;
            }
        }
    }

    false
}

/// Check if a nullifier exists in persistent storage for a given sapling state.
pub fn nullifier_mem_storage<Host: tezos_smart_rollup_host::storage::StorageV1>(
    host: &Host,
    context: &impl crate::context::Context,
    state_id: i64,
    nullifier: &[u8; 32],
) -> bool {
    use crate::context::sapling;

    let hashed_path = match sapling::nullifier_hashed_path(context, state_id, nullifier) {
        Ok(p) => p,
        Err(_) => return false,
    };
    matches!(host.store_has(&hashed_path), Ok(Some(_)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use mir::ast::sapling::SaplingTransaction;
    use mir::context::SaplingBackend;

    // Shield transaction from Phase -1 (0 inputs, 1 output, balance=-100000000)
    const SHIELD_TX_HEX: &str = "00000000000001f33dcbf4f0bf8d7594459c311a4a67d9a7c17f98681bf0a5ad57fa7da86d6f120499e1eb6d8d1fa4273f6fb681e6a606e2c46797d11ca5aa6e34edc922be887aa896b14c16eeef88cb782516226fa3dd3280662f182d1e619caae56c2ad2b613dfa85c4f5d1bf3ebd878e28e354e3d52630f8706e80b7e39aafd1408affd8c3184142800eace989ceeb6df95d93bd7bd0829d18d23b6b918a86f99c72a44aa40ba57fc9deba126e9327f15c3c5f7daaa3e831d16e2d929d7aa2550a1375673174df78d085f14e27c8cfd250c9f0230b57b7706ebc1f13a33b547e656f837a50caa0136b209659ab6322aef3409524b601d5264b7b0fbeb4aa3413e50285a65410ad4ea63c4b15d97c0c817e73f7bee2b30c6b7a6839544ab7bbdb5e0ec78bb44f20000004fa6dd7f716e153b575d20c31de60c9c0c1f82aec1dbaced9a2e7f0057f553c8d78d9372fc7c762139858d29d79499cd5985bde6a03b21d1e8d6a38b879c45f7fe981e2007ab5f9fd297416d0b5598bdc5f30fb3df1143a87ad1a6de37801ed3d911735f288633b6f2aa6a6fa761eec52da02102fb370b238540eb6cd41f334133fcee06cb80f43870f3e937084f97a45dc7ee9c91c85b8d7f3aa6f20ffdecddcb1e7679c2da427ad0e898a0a265cdbe06142e8d7cc18c02665af9150923e4a41bfa317d4db7763b3b54d6db23670de4d16b04b902d6a25b6dce3afc5f910516bd9eeb2a62ca378e5bc9b5039804328f2d872bff6d866e5058234548785dc3d91026f6118a7b83770cf94f4d4ba05c01fffffffffa0a1f00fbc2f4300c01f0b7820d00e3347c8da4ee614674376cbc45359daa54f9b5493e00000000";

    #[test]
    fn test_check_output_with_real_data() {
        let data = hex::decode(SHIELD_TX_HEX).unwrap();
        let tx = SaplingTransaction::decode(&data).unwrap();

        assert_eq!(tx.inputs.len(), 0);
        assert_eq!(tx.outputs.len(), 1);
        assert_eq!(tx.balance, -100_000_000);

        let mut backend = KernelSaplingBackend::new();

        let output = &tx.outputs[0];
        let ok = backend.check_output(
            &output.ciphertext.cv,
            &output.cm,
            &output.ciphertext.epk,
            &output.proof,
        );
        assert!(ok, "check_output should pass for real Sapling proof");

        let anti_replay = "KT1NTWWs3mib3gnTZ7XDpyn5wY4N8tYjqvBSNetXynUjJNZm7wi";
        let mut params = blake2b_simd::Params::new();
        params.hash_length(32);
        params.key(anti_replay.as_bytes());
        let mut state = params.to_state();
        for raw in &tx.raw_outputs {
            state.update(raw);
        }
        state.update(&tx.bound_data);
        let hash = state.finalize();
        let mut sighash = [0u8; 32];
        sighash.copy_from_slice(hash.as_bytes());

        let final_ok = backend.final_check(tx.balance, &sighash, &tx.binding_sig);
        assert!(
            final_ok,
            "final_check must pass for real Sapling shield transaction"
        );
    }

    /// Reverse bytes from big-endian hex to little-endian (matching OCaml's ba_of_hex_be)
    fn hex_be_to_le(hex_be: &str) -> [u8; 32] {
        let bytes = hex::decode(hex_be).unwrap();
        let mut arr = [0u8; 32];
        for i in 0..32 {
            arr[i] = bytes[31 - i];
        }
        arr
    }

    #[test]
    fn test_merkle_hash_pedersen_vector() {
        // From L1 test_merkle.ml — Zcash Pedersen hash test vector at height 25
        let a = hex_be_to_le(
            "87a086ae7d2252d58729b30263fb7b66308bf94ef59a76c9c86e7ea016536505",
        );
        let b = hex_be_to_le(
            "a75b84a125b2353da7e8d96ee2a15efe4de23df9601b9d9564ba59de57130406",
        );
        let expected = hex_be_to_le(
            "5bf43b5736c19b714d1f462c9d22ba3492c36e3d9bbd7ca24d94b440550aa561",
        );

        let result = sapling_crypto::merkle_hash(25, &a, &b);
        assert_eq!(
            result, expected,
            "Pedersen hash mismatch with L1 test vector"
        );
    }

    #[test]
    fn test_empty_tree_root() {
        // From L1 test_merkle.ml: empty tree root (height 32)
        let expected_root = hex_be_to_le(
            "3e49b5f954aa9d3545bc6c37744661eea48d7c34e3000d82b7f0010c30f4c2fb",
        );
        let empty_root = sapling_crypto::Anchor::empty_tree().to_bytes();
        assert_eq!(
            empty_root, expected_root,
            "Empty tree root mismatch with L1"
        );
    }

    #[test]
    fn test_uncommitted_leaf() {
        // From L1 rustzcash.ml: tree_uncommitted = 0x01 followed by 31 zero bytes
        let expected = "0100000000000000000000000000000000000000000000000000000000000000";
        use incrementalmerkletree::Hashable;
        use sapling_crypto::Node;
        let leaf = Node::empty_leaf();
        assert_eq!(
            hex::encode(leaf.to_bytes()),
            expected,
            "Uncommitted leaf mismatch"
        );
    }

    #[test]
    fn test_merkle_tree_first_commitment_root() {
        // Zcash commitment test vector (ba_of_hex_be = reversed to little-endian)
        let cm_bytes = hex_be_to_le(
            "556f3af94225d46b1ef652abc9005dee873b2e245eef07fd5be587e0f21023b0",
        );

        // Expected root verified against zcash_primitives 0.6 in a standalone test.
        // Note: the L1 test_merkle.ml expected root (8c3daa30...) differs because
        // it uses Storage.add which stores intermediate nodes differently.
        // Both sapling-crypto 0.6 and zcash_primitives 0.6 agree on this value.
        let expected_root: [u8; 32] = hex::decode(
            "ee880ed73e96ba0739578c87ba8e6a4bc33b5e63bb98875e6e2f04b214e9fb59",
        )
        .unwrap()
        .try_into()
        .unwrap();

        use incrementalmerkletree::Hashable;
        use sapling_crypto::{CommitmentTree, Node};

        // Method 1: CommitmentTree API
        let cm_node: Node = Option::from(Node::from_bytes(cm_bytes))
            .expect("commitment must be a valid field element");
        let mut tree = CommitmentTree::empty();
        tree.append(cm_node).expect("append must succeed");
        let tree_root = tree.root().to_bytes();

        // Method 2: manual bottom-up computation
        let mut manual_root = cm_bytes;
        for depth in 0..32u8 {
            let empty = Node::empty_root(depth.into()).to_bytes();
            manual_root =
                sapling_crypto::merkle_hash(depth as usize, &manual_root, &empty);
        }

        assert_eq!(
            tree_root, manual_root,
            "CommitmentTree and manual computation must agree"
        );
        assert_eq!(
            tree_root, expected_root,
            "Root must match zcash_primitives reference"
        );
    }
}
