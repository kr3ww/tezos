// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! A' — the generic append-only Merkle accumulator, held in the zk runtime's
//! durable storage. Trees are namespaced `(caller, tag)`: `caller` is the
//! gateway-provided `X-Tezos-Sender` (contract A cannot touch B's tree), `tag`
//! is a contract-chosen identifier (multiple trees per contract → one per asset
//! for multi-asset). Leaves are opaque 32-byte values — the runtime knows
//! nothing about notes, nullifiers, or assets.
//!
//! Per pool: `frontier` (the incremental right edge, [Node;DEPTH]), `count`
//! (leaves), and `roots` (the valid historical-root set — one storage key per
//! root, "any historical root valid forever", same profile as a Sapling anchor
//! history). Atomicity of `append` with the calling op is provided by NAC (the
//! durable write is journaled and reverts with the frame).

use tezos_smart_rollup_host::path::OwnedPath;
use tezos_smart_rollup_host::storage::StorageV1;
use tezosx_interfaces::TezosXRuntimeError;

use crate::merkle::{append_one, zero_hashes, Node, DEPTH, ZERO};

const FRONTIER_BYTES: usize = DEPTH * 32;

fn storage_err(ctx: &str) -> impl Fn(tezos_smart_rollup_host::runtime::RuntimeError) -> TezosXRuntimeError + '_ {
    move |e| TezosXRuntimeError::Custom(format!("zk accumulator storage ({ctx}): {e:?}"))
}

fn owned(p: String) -> Result<OwnedPath, TezosXRuntimeError> {
    OwnedPath::try_from(p)
        .map_err(|e| TezosXRuntimeError::Custom(format!("zk accumulator path: {e:?}")))
}

/// Pool path prefix = `/zk/trees/<blake2s(caller ‖ tag) hex>`, namespacing each
/// tree under a fixed-length, path-safe key.
fn pool_prefix(caller: &[u8], tag: &[u8]) -> String {
    let mut buf = Vec::with_capacity(caller.len() + tag.len());
    buf.extend_from_slice(caller);
    buf.extend_from_slice(tag);
    let key = blake2s_simd::Params::new().hash_length(32).hash(&buf);
    format!("/zk/trees/{}", hex::encode(key.as_bytes()))
}

fn read_count<H: StorageV1>(host: &H, prefix: &str) -> Result<u64, TezosXRuntimeError> {
    let p = owned(format!("{prefix}/count"))?;
    match host.store_has(&p).map_err(storage_err("count has"))? {
        Some(_) => {
            let bytes = host.store_read_all(&p).map_err(storage_err("count read"))?;
            let arr: [u8; 8] = bytes
                .try_into()
                .map_err(|_| TezosXRuntimeError::Custom("zk accumulator: bad count".into()))?;
            Ok(u64::from_be_bytes(arr))
        }
        None => Ok(0),
    }
}

fn read_frontier<H: StorageV1>(
    host: &H,
    prefix: &str,
) -> Result<[Node; DEPTH], TezosXRuntimeError> {
    let p = owned(format!("{prefix}/frontier"))?;
    let mut frontier = [ZERO; DEPTH];
    if host.store_has(&p).map_err(storage_err("frontier has"))?.is_some() {
        let bytes = host.store_read_all(&p).map_err(storage_err("frontier read"))?;
        if bytes.len() != FRONTIER_BYTES {
            return Err(TezosXRuntimeError::Custom(
                "zk accumulator: bad frontier length".into(),
            ));
        }
        for (i, slot) in frontier.iter_mut().enumerate() {
            slot.copy_from_slice(&bytes[i * 32..(i + 1) * 32]);
        }
    }
    Ok(frontier)
}

/// Append `leaves` to the `(caller, tag)` tree. Records each resulting root in
/// the valid-roots set. Returns the final root and the new leaf count.
pub fn append<H: StorageV1>(
    host: &mut H,
    caller: &[u8],
    tag: &[u8],
    leaves: &[Node],
) -> Result<(Node, u64), TezosXRuntimeError> {
    let prefix = pool_prefix(caller, tag);
    let z = zero_hashes();
    let mut frontier = read_frontier(host, &prefix)?;
    let mut count = read_count(host, &prefix)?;
    let mut root = z[DEPTH]; // empty-tree root if no leaves appended

    for leaf in leaves {
        root = append_one(&mut frontier, count, *leaf, &z);
        count += 1;
        // record the new root as valid (one key per root).
        let rp = owned(format!("{prefix}/roots/{}", hex::encode(root)))?;
        host.store_write_all(&rp, &[]).map_err(storage_err("root write"))?;
    }

    // persist frontier + count.
    let mut fb = Vec::with_capacity(FRONTIER_BYTES);
    for node in &frontier {
        fb.extend_from_slice(node);
    }
    host.store_write_all(&owned(format!("{prefix}/frontier"))?, &fb)
        .map_err(storage_err("frontier write"))?;
    host.store_write_all(&owned(format!("{prefix}/count"))?, &count.to_be_bytes())
        .map_err(storage_err("count write"))?;

    Ok((root, count))
}

/// Is `root` a valid historical root of the `(caller, tag)` tree?
pub fn is_known_root<H: StorageV1>(
    host: &H,
    caller: &[u8],
    tag: &[u8],
    root: &Node,
) -> Result<bool, TezosXRuntimeError> {
    let prefix = pool_prefix(caller, tag);
    let rp = owned(format!("{prefix}/roots/{}", hex::encode(root)))?;
    Ok(host.store_has(&rp).map_err(storage_err("root has"))?.is_some())
}

#[cfg(test)]
mod tests {
    use super::*;
    use tezos_evm_runtime::runtime::MockKernelHost;

    fn leaf(n: u8) -> Node {
        let mut x = ZERO;
        x[31] = n;
        x
    }

    // Same golden as merkle.rs: appending [1,2,3] yields this root.
    const GOLDEN_FINAL_ROOT: &str =
        "f1c88c5d2b04434a792962ad6ad8f949a9640bc924526248c33e3c013d80d200";

    #[test]
    fn append_then_known_root_and_namespacing() {
        let mut host = MockKernelHost::default();
        let caller = b"KT1A".as_slice();
        let tag = b"".as_slice();

        let (root, count) = append(
            &mut host,
            caller,
            tag,
            &[leaf(1), leaf(2), leaf(3)],
        )
        .unwrap();

        // root matches the golden incremental-tree root, count advanced.
        assert_eq!(hex::encode(root), GOLDEN_FINAL_ROOT);
        assert_eq!(count, 3);

        // the produced root is known; a random root is not.
        assert!(is_known_root(&host, caller, tag, &root).unwrap());
        assert!(!is_known_root(&host, caller, tag, &leaf(99)).unwrap());

        // intermediate roots (after 1 and 2 leaves) are also valid forever.
        let z = zero_hashes();
        let mut f = [ZERO; DEPTH];
        let r1 = append_one(&mut f, 0, leaf(1), &z);
        assert!(is_known_root(&host, caller, tag, &r1).unwrap());

        // namespacing: a DIFFERENT caller does not see this tree's roots.
        assert!(!is_known_root(&host, b"KT1B".as_slice(), tag, &root).unwrap());
    }
}
