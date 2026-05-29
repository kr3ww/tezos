# `shielded-pool-cairo` — M1a pipeline-of-one

This directory holds the Cairo0 sources, proving-time params, and the
generated proof fixtures for the **shielded pool** Cairo programs that the
kernel-side `cairovm-verifier` exercises. It is *not* a Rust crate.

## Layout

```
src/
  m1a_toy.cairo       — M1a toy program (constant 42 to output).
                        Declares all 11 builtins so stwo-cairo's adapter
                        sets up PublicSegmentContext correctly; without
                        them adapt() panics with a TryFromIntError on
                        a relocated pointer that doesn't fit u32.
  m1a_params.json     — Proving parameters passed to run_and_prove
                        --params_json. Must stay in lock-step with
                        cairovm-verifier/tests/m1a_toy_program.rs::m1a_params().

tests/data/
  m1a_toy_compiled.json — `cairo-compile --proof_mode` output.
  m1a_toy_proof.bin     — `run_and_prove --proof-format extended-binary`
                        output, the same bincode + bzip2 carriage format
                        the kernel verifier accepts.
```

## Regenerating from scratch

Requires:
- `scarb` 2.17+ (Cairo toolchain installer)
- `cairo-compile` from the `cairo-lang` Python package (install in a venv —
  the package is large and conflicts with system Python on most distros).
- `stwo-cairo` checked out at the rev that `cairovm-verifier`'s `Cargo.toml`
  pins (currently `467d5c6d`), with `run_and_prove` built in release.

```bash
cairo-compile src/m1a_toy.cairo \
    --output tests/data/m1a_toy_compiled.json --proof_mode

run_and_prove \
    --program tests/data/m1a_toy_compiled.json --program_type json \
    --proof_path tests/data/m1a_toy_proof.bin --proof-format extended-binary \
    --params_json src/m1a_params.json --verify
```

The proof takes ~4 minutes to produce on a recent x86_64 laptop in release
mode (`RUSTFLAGS='-C target-cpu=native -C opt-level=3'`).

## What M1a proves

That we can take a Cairo program *we wrote*, compile it, produce a
stwo-cairo proof of it, and verify that proof through the kernel-side
`cairovm-verifier` crate — without leaning on the upstream
`all_opcode_components` fixture for proof material. Until this lands, the
only proof material we'd ever exercised was stwo-cairo's own testsuite
output.

M1a does *not* implement anything pool-related — no Merkle membership, no
nullifier construction, no value balance. The toy program writes one
constant to the output segment, and the kernel verifier surfaces it via
`VerifiedStatement.public_output`. M1b builds the real pool primitives on
top of this pipeline.
