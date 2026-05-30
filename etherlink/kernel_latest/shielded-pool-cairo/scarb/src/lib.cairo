// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-License-Identifier: MIT
//
// M1c — shielded-pool op, witness-driven (Cairo 1+).
//
// Same semantics as M1b's Cairo0 shielded_op.cairo but inputs arrive as
// `main` args at prove time (via stwo-cairo's `--program_arguments_file`)
// instead of compile-time `const`s. One compiled program proves every
// transaction shape — the property that makes "one gnark trusted setup
// per pool" achievable (without M1c each new tx is its own program ⇒ its
// own R1CS ⇒ its own setup).
//
// Stubs in place (same as M1b):
//   - Spend-binding: assert(spend_key == STUB_SPEND_KEY). Real WOTS+ is M4.
//   - Merkle: depth-4 linear hash chain (no is_left bits). Real Merkle is M2.2+.
//   - Range checks: skipped in M1c.0 (trust the args' range; M1b+ adds builtin).
//
// Public output, ordered for the Michelson pool's decode in pool.mligo:
//   [0] expected_root
//   [1] nullifier
//   [2] new_commitment
//   [3] fee

use core::pedersen::pedersen;

const STUB_SPEND_KEY: felt252 =
    0x736861726564737465616c747920706c6163652068657265206e6f7766;

#[executable]
fn main(
    spend_key: felt252,
    cm_value: felt252,
    cm_randomness: felt252,
    cm_owner: felt252,
    sibling_0: felt252,
    sibling_1: felt252,
    sibling_2: felt252,
    sibling_3: felt252,
    new_value: felt252,
    new_randomness: felt252,
    new_owner: felt252,
    fee: felt252,
) -> Array<felt252> {
    // (1) Spend-binding stub.
    assert(spend_key == STUB_SPEND_KEY, 'bad spend_key');

    // (2) Value balance.
    assert(cm_value == new_value + fee, 'value balance');

    // (3) Spent commitment: cm = Pedersen(Pedersen(value, randomness), owner)
    let cm_partial = pedersen(cm_value, cm_randomness);
    let cm_spent = pedersen(cm_partial, cm_owner);

    // (4) Nullifier: nf = Pedersen(spend_key, cm_spent)
    let nullifier = pedersen(spend_key, cm_spent);

    // (5) Merkle walk to expected_root (linear chain stub, smaller-felt-first
    //     ordering NOT applied here — same convention as M1b shielded_op.cairo).
    let root_0 = pedersen(cm_spent, sibling_0);
    let root_1 = pedersen(root_0, sibling_1);
    let root_2 = pedersen(root_1, sibling_2);
    let expected_root = pedersen(root_2, sibling_3);

    // (6) New commitment.
    let new_cm_partial = pedersen(new_value, new_randomness);
    let new_commitment = pedersen(new_cm_partial, new_owner);

    // (7) Public output in pool's decode order.
    array![expected_root, nullifier, new_commitment, fee]
}
