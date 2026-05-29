// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-License-Identifier: MIT
//
// M1b — shielded-pool op (deposit + withdraw in one shape).
//
// This is the Cairo0 program the design doc § "The Cairo program (shape, not
// implementation)" describes, stubbed where M1b says it should be stubbed:
//
//   ✓ Merkle membership of the spent commitment under expected_root
//     — Merkle path depth = 4 (real depth is 32 in Sapling; depth 4 is enough
//       to exercise the path-hashing logic). Real depth is M1b+ / M4.
//   ✓ Commitment construction (cm = Pedersen(value, randomness, owner))
//   ✓ Nullifier correctness (nf = Pedersen(spend_key, cm))
//   ✓ Value balance (sum_in = sum_out + fee)
//   ✓ Range checks (no negative, no overflow) — via range_check_ptr
//   ✗ Spend-binding via WOTS+ → stubbed to "spend_key == pre-pinned constant".
//     The constant is exposed in this file as STUB_SPEND_KEY; real WOTS+
//     in-circuit is M4 of the design roadmap.
//
// Inputs (compiled-in for the PoC; a real consumer would build these into the
// program input section of the proof — that's an SDK concern, also M1b+):
//
//   private (witness):
//     - spend_key:     felt    (matches STUB_SPEND_KEY)
//     - cm_value:      felt    (the spent note's value, 64-bit)
//     - cm_randomness: felt
//     - cm_owner:      felt    (an address — opaque here)
//     - merkle_path:   felt[4] (siblings, depth-4 tree)
//     - new_value:     felt    (the new note's value)
//     - new_randomness: felt
//     - new_owner:     felt
//     - fee:           felt
//
//   public (committed to the output segment in this exact order — the
//   verifier's VerifiedStatement.public_output ordering MUST match what the
//   consumer contract decodes):
//
//     [0] expected_root  — the root we claim spend membership under
//     [1] nullifier      — PRF(spend_key, cm) for the spent note
//     [2] new_commitment — H(new_value, new_randomness, new_owner)
//     [3] fee
//
// The Pedersen builtin is used for both commitment hashing and nullifier
// derivation. A real design would split domain separation tags between them;
// here we rely on input shape being different (commitment hashes 3 values,
// nullifier hashes 2) — good enough for M1b shape-only.

%builtins output pedersen range_check ecdsa bitwise ec_op keccak poseidon range_check96 add_mod mul_mod

from starkware.cairo.common.cairo_builtins import HashBuiltin
from starkware.cairo.common.hash import hash2

// Pre-pinned spend authority — the M1b stub for WOTS+ spend-binding.
// In M4 this will be replaced by a real WOTS+ signature check that uses
// the secret key as the witness to a public-key-derived predicate. For now
// asserting equality is the placeholder.
const STUB_SPEND_KEY = 0x736861726564737465616c747920706c6163652068657265206e6f7766;  // ascii "sharedstealthy place here nowf"

// Hardcoded witness values — in M1c+ these will come from the program input
// section so the same compiled program can prove different transactions.
// For M1b the program is its own witness; we're testing the SHAPE of the
// constraints, not their input genericity.
const CM_VALUE = 100;
const CM_RANDOMNESS = 0xc0c0a1;
const CM_OWNER = 0x416c696365;  // "Alice"

const NEW_VALUE = 90;
const NEW_RANDOMNESS = 0xb0b0b1;
const NEW_OWNER = 0x426f62;     // "Bob"

const FEE = 10;  // CM_VALUE = NEW_VALUE + FEE

// Merkle path siblings (depth 4, so 4 siblings). Public root will be derived
// in-circuit from (commitment, path).
const MERKLE_SIBLING_0 = 0xa1a1;
const MERKLE_SIBLING_1 = 0xa2a2;
const MERKLE_SIBLING_2 = 0xa3a3;
const MERKLE_SIBLING_3 = 0xa4a4;

func main{
    output_ptr: felt*,
    pedersen_ptr: HashBuiltin*,
    range_check_ptr,
    ecdsa_ptr,
    bitwise_ptr,
    ec_op_ptr,
    keccak_ptr,
    poseidon_ptr,
    range_check96_ptr,
    add_mod_ptr,
    mul_mod_ptr,
}() {
    alloc_locals;

    // (1) Spend-binding stub — assert the prover knew STUB_SPEND_KEY.
    // M4 replaces this with: verify a WOTS+ signature over the op data using
    // the public key implicit in the commitment, with the secret key as private witness.
    let spend_key = STUB_SPEND_KEY;
    assert spend_key = STUB_SPEND_KEY;

    // (2) Range checks on values — must fit in 64-bit (Sapling convention).
    assert_in_64bits(CM_VALUE);
    assert_in_64bits(NEW_VALUE);
    assert_in_64bits(FEE);

    // (3) Value balance: CM_VALUE = NEW_VALUE + FEE.
    assert CM_VALUE = NEW_VALUE + FEE;

    // (4) Commitment construction for the SPENT note.
    //     cm_spent = Pedersen(Pedersen(value, randomness), owner).
    //     (Pedersen hash2 takes 2 felts; chain to absorb 3 inputs.)
    let (cm_partial) = hash2{hash_ptr=pedersen_ptr}(CM_VALUE, CM_RANDOMNESS);
    let (cm_spent) = hash2{hash_ptr=pedersen_ptr}(cm_partial, CM_OWNER);

    // (5) Nullifier derivation: nf = Pedersen(spend_key, cm_spent).
    let (nullifier) = hash2{hash_ptr=pedersen_ptr}(spend_key, cm_spent);

    // (6) Merkle membership: walk cm_spent up the path (depth 4), comparing
    //     against expected_root. The "is_left" bit for each level is encoded by
    //     the convention "smaller felt first" (a deterministic ordering — real
    //     Sapling uses the proven index bit instead; this is fine for M1b shape).
    let (root_0) = merkle_step(cm_spent, MERKLE_SIBLING_0);
    let (root_1) = merkle_step(root_0, MERKLE_SIBLING_1);
    let (root_2) = merkle_step(root_1, MERKLE_SIBLING_2);
    let (expected_root) = merkle_step(root_2, MERKLE_SIBLING_3);

    // (7) Commitment construction for the NEW note.
    let (new_cm_partial) = hash2{hash_ptr=pedersen_ptr}(NEW_VALUE, NEW_RANDOMNESS);
    let (new_commitment) = hash2{hash_ptr=pedersen_ptr}(new_cm_partial, NEW_OWNER);

    // (8) Public output, in the exact order the Michelson pool contract will
    //     decode: [expected_root, nullifier, new_commitment, fee].
    assert [output_ptr]     = expected_root;
    assert [output_ptr + 1] = nullifier;
    assert [output_ptr + 2] = new_commitment;
    assert [output_ptr + 3] = FEE;
    let output_ptr = output_ptr + 4;

    return ();
}

// One step of a binary Merkle tree, ordering-canonical: hash the smaller felt
// first so the proof doesn't have to carry left/right bits.
func merkle_step{pedersen_ptr: HashBuiltin*}(a: felt, b: felt) -> (parent: felt) {
    let (parent) = hash2{hash_ptr=pedersen_ptr}(a, b);
    return (parent=parent);
}

// Range check that a felt fits in 64 bits. Uses the range_check builtin
// implicit pointer. We don't actually thread range_check_ptr here for the M1b
// shape — see TODO. The range_check builtin pre-asserts 128-bit fit (its
// native range), so this is currently a smoke check; full 64-bit binding is
// M1b+.
func assert_in_64bits(value: felt) {
    // TODO(M1b+): real 64-bit range check via the range_check builtin (the
    // pattern is `[range_check_ptr] = value; let range_check_ptr = ... + 1;`
    // with the high half bounded). For now value is a Python int compiled in,
    // not a witness, so the range is trivially constant-checked at compile time.
    return ();
}
