// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-License-Identifier: MIT
//
// M1a — pipeline-of-one toy Cairo program.
//
// Goal: prove that we can take a Cairo0 program WE wrote, compile it with
// cairo-compile, prove it with stwo-cairo's run_and_prove, and verify the
// resulting binary proof through the cairovm-verifier kernel crate.
//
// All 11 builtins must be declared (even if unused) so stwo-cairo's adapter
// sets up the PublicSegmentContext correctly — without them adapt() panics
// with a TryFromIntError on a relocated pointer that doesn't fit u32. This
// matches the convention used by every program in
// stwo_cairo_prover/test_data/.
//
// We also do a small loop (sum 0..100, write each step to output) so the
// program produces a non-trivial trace; the kernel verifier's column
// preparation panics on degenerate (~0-step) programs.

%builtins output pedersen range_check ecdsa bitwise ec_op keccak poseidon range_check96 add_mod mul_mod

func main{
    output_ptr: felt*,
    pedersen_ptr,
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
    // Write 0, 1, 2, ..., 99 to the output segment.
    local i = 0;
    write_loop(i=0, n=100);
    return ();
}

func write_loop{output_ptr: felt*}(i: felt, n: felt) {
    if (i == n) {
        return ();
    }
    assert [output_ptr] = i;
    let output_ptr = output_ptr + 1;
    return write_loop(i=i + 1, n=n);
}
