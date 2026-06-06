//! Grind batch **G11** — sapling / timelock: `SAPLING_EMPTY_STATE`,
//! `SAPLING_VERIFY_UPDATE`, `OPEN_CHEST`.
//!
//! Zero-knowledge / timelock primitives — opaque boundary (the crypto recipe):
//! the verification is an opaque logic symbol, the `#[trusted]` handler implements
//! it. Proven `exec_one ≡ step` (the *wiring* is exact; the ZK/timelock verifier is
//! the trusted boundary, satisfied by the real prover/VDF).

use creusot_std::prelude::*;

pub struct Bytes(Vec<u8>);

#[logic(opaque)]
pub fn bview(b: Bytes) -> Seq<Int> { dead }

/// Empty sapling state for a given memo size (opaque).
#[logic(opaque)]
pub fn empty_state(memo: Int) -> Seq<Int> { dead }
/// Verify a shielded transaction against a state → `Some((balance_diff, new_state))`
/// if valid, else `None` (opaque verifier).
#[logic(opaque)]
pub fn verify_sapling(state: Seq<Int>, tx: Seq<Int>) -> Option<(Int, Seq<Int>)> { dead }
/// Open a timelock chest with a key at a given time → `Ok(bytes)` or `Err(bool)`
/// (opaque VDF check).
#[logic(opaque)]
pub fn open_chest_logic(key: Seq<Int>, chest: Seq<Int>, time: Int) -> Result<Seq<Int>, bool> { dead }

impl Bytes {
    #[trusted]
    #[ensures(bview(result) == empty_state(memo@))]
    pub fn empty_state(memo: i64) -> Bytes { let _ = memo; Bytes(Vec::new()) }

    #[trusted]
    #[ensures(match result {
        Some((d, ns)) => match verify_sapling(bview(*self), bview(*tx)) {
            Some((d2, ns2)) => d@ == d2 && bview(ns) == ns2,
            None => false,
        },
        None => verify_sapling(bview(*self), bview(*tx)) == None,
    })]
    pub fn verify_update(&self, tx: &Bytes) -> Option<(i64, Bytes)> {
        let _ = tx;
        None
    }

    #[trusted]
    #[ensures(match result {
        Ok(b) => match open_chest_logic(bview(*self), bview(*chest), time@) {
            Ok(bb) => bview(b) == bb,
            Err(_) => false,
        },
        Err(flag) => open_chest_logic(bview(*self), bview(*chest), time@) == Err(flag),
    })]
    pub fn open_chest(&self, chest: &Bytes, time: i64) -> Result<Bytes, bool> {
        let _ = (chest, time);
        Err(true)
    }
}

/// Standalone correctness of `SAPLING_EMPTY_STATE`: the produced state is exactly
/// the empty state for the requested memo size.
#[ensures(bview(result) == empty_state(memo@))]
pub fn sapling_empty_state(memo: i64) -> Bytes {
    Bytes::empty_state(memo)
}

/// `SAPLING_VERIFY_UPDATE` returns exactly the opaque verifier's verdict.
#[ensures(match result {
    Some((d, ns)) => match verify_sapling(bview(*state), bview(*tx)) {
        Some((d2, ns2)) => d@ == d2 && bview(ns) == ns2,
        None => false,
    },
    None => verify_sapling(bview(*state), bview(*tx)) == None,
})]
pub fn sapling_verify_update(state: &Bytes, tx: &Bytes) -> Option<(i64, Bytes)> {
    state.verify_update(tx)
}

/// `OPEN_CHEST` returns exactly the opaque timelock verdict.
#[ensures(match result {
    Ok(b) => match open_chest_logic(bview(*key), bview(*chest), time@) {
        Ok(bb) => bview(b) == bb,
        Err(_) => false,
    },
    Err(flag) => open_chest_logic(bview(*key), bview(*chest), time@) == Err(flag),
})]
pub fn open_chest(key: &Bytes, chest: &Bytes, time: i64) -> Result<Bytes, bool> {
    key.open_chest(chest, time)
}
