# M1c — Cairo 1+ witness-driven path: findings + state

Session 2026-05-30. Goal of step 1 (per the plan in
[M2_DESIGN.md](M2_DESIGN.md) and discussed live): port `shielded_op` from
Cairo0 (compile-time constants) to Cairo 1+ (parametric `main` args), so
that ONE compiled program + ONE trusted setup can wrap every transaction
of the pool. This document records what worked, what didn't, and what's
needed to actually close M1c.

## TL;DR

- Cairo 1+ `shielded_op` source written, compiles cleanly via Scarb.
- `stwo-cairo run_and_prove` produces a valid STARK proof of it **after
  patching an upstream bug** (see § ECDSA patch below).
- The proof passes stwo-cairo's own `verify_cairo` (run_and_prove --verify).
- The proof **fails** the kernel's `verify_fixed_cairo_circuit`: the
  circuit verifier at our pinned `stwo-circuits 2591775` is hyper-tuned
  for Cairo0 program shapes and rejects M1c proofs because they activate
  4 additional opcode components (`add_opcode`, `jnz_opcode_non_taken`,
  `jnz_opcode_taken`, `jump_opcode_rel_imm`) coming from Cairo 1+'s
  Sierra→CASM compilation and `cairo_execute` bootloader.
- The "SNARK path E2E with Cairo 1+" is architecturally feasible, but
  needs a new gnark moulinette setup for the M1c shape — and that needs
  a circuit-shape JSON we don't yet have a tool to extract from a binary
  STARK proof.

M1c is **not closed** in this session. The Cairo 1+ source + STARK proof
fixture + diagnostic tests are landed for future work.

## Why we chose Cairo 1+ in the first place

The Cairo0 hint pattern `%{ ids.x = program_input["x"] %}` for
witness-driven inputs requires the cairo-lang Python runtime to execute
the hint expression. stwo-cairo's `cairo-vm` runner uses
`BuiltinHintProcessor::new_empty()` which only supports a fixed set of
built-in hints — no arbitrary Python. Our first attempt
(`shielded_op_v2.cairo`, removed) crashed immediately at `%{`.

Cairo 1+ via `#[executable] fn main(args)` solves the witness-driven
problem natively: args go in as `cairo-lang-runner::Arg::Value`
felt252s, no Python hints needed. The trade-off is a different proof
shape (more opcodes, bigger program memory) — which is what bit us.

## What's landed in this commit

```
scarb/
  Scarb.toml       # Cairo 1+ project manifest (enable-gas=false required for executable target)
  src/
    lib.cairo      # The Cairo 1+ shielded_op: main(spend_key, cm_*, siblings_*, new_*, fee) -> Array<felt252>
  inputs/
    withdraw_a.json  # One transaction's witness as JSON `[ "0x...", ... ]` (12 hex felts)

tests/data/
  shielded_op_cairo1_proof.bin  # 1.1 MB STARK proof of the above, produced with patched stwo-cairo

patches/
  stwo-cairo-public-segment-context-from-builtins.patch  # The ECDSA fix (see below)

../cairovm-verifier/tests/
  m1c_cairo1_witness_driven.rs   # 1 passing + 1 failing test (deserialize OK, verify rejects)
  m1c_diagnostic.rs              # Helper that diffs M1b vs M1c proof structure
```

## ECDSA patch (upstream stwo-cairo bug)

`stwo_cairo_adapter::adapter::adapt()` hardcodes:

```rust
// TODO(Ohad): take this from the input.
let public_segment_context = PublicSegmentContext::bootloader_context();
```

`bootloader_context()` marks all 11 builtin segments as "present", which
causes `extract_public_segments` (in the prover witness) to read 11
memory cells at `initial_ap`/`final_ap` as builtin pointers. For Cairo
1+ executables that only declare 2 builtins (output + pedersen), the
extra 9 cells contain arbitrary memory contents — and the ECDSA slot
ends up with `start_ptr=5, stop_ptr=550` (some random non-zero values).
The verifier then asserts `ECDSA segment is not empty` and panics.

Fix in `patches/stwo-cairo-public-segment-context-from-builtins.patch`:
derive `PublicSegmentContext` from the runner's actual `BuiltinSegments`
(which DOES respect what the program declared) instead of the
unconditional `bootloader_context()`. This closes the TODO and unblocks
Cairo 1+ proving.

The patch should be a PR upstream to `starkware-libs/stwo-cairo`. For
now it lives as a `.patch` file here; apply with `git apply` after
cloning stwo-cairo @ `467d5c6d`.

## Why the kernel verifier still rejects M1c proofs after the patch

The patch fixes the prover side. The proof now passes stwo-cairo's own
`verify_cairo`. But the **kernel** uses `verify_fixed_cairo_circuit`
from `circuit_cairo_air` (stwo-circuits `2591775`), which is the
"circuit-shaped" verifier intended to be itself provable in zk
(recursion / on-chain). That verifier's constraints are baked at
circuit-build time and assume a fixed set of components are enabled at
fixed log_sizes.

Comparison from `m1c_diagnostic`:

| | M1b (Cairo0 shielded_op) | M1c (Cairo 1+ shielded_op) |
|---|---|---|
| `program_len` | 107 cells | 417 cells (cairo_execute wrapper) |
| `output_len` | 4 felts | 5 felts (array length prefix) |
| Components enabled | 32 | 36 (+4 extras) |
| Extras | — | `add_opcode`, `jnz_opcode_non_taken`, `jnz_opcode_taken`, `jump_opcode_rel_imm` |

The 4 extras are standard Cairo opcodes — they exist in
`all_components::<QM31>()` — but `verify_fixed_cairo_circuit` was tuned
for a specific shape (the all_components_one_query fixture's shape)
that has them at certain log_sizes. Our M1c proof has them at different
log_sizes, breaking circuit constraint evaluation.

The kernel returns `VerifyError::Invalid`. The underlying string from
stwo-circuits is simply "Verification failed" with no further detail —
the `is_circuit_valid()` boolean check fails without pinpointing the
violating constraint.

## What's needed to close M1c (next session(s))

Two valid paths.

### Path A — SNARK wrap (the moulinette doesn't depend on `verify_fixed_cairo_circuit`)

The kernel's `verify_moulinette_proof` only checks a Groth16 pairing —
it doesn't independently re-verify the STARK. So if we can produce a
Groth16 proof attesting "I know a Stwo proof of program X with output
Y", the kernel will accept it regardless of how the kernel's STARK
verifier would treat that Stwo proof.

The gnark moulinette circuit (`stwo-gnark-verifier` @ `dd44a6f6`) is
shape-locked at trusted-setup time: its constraints are generated from
a CircuitShape. To wrap our M1c proof, we'd need:

1. **Extract a CircuitShape from the M1c STARK proof.** This is the
   blocker for a local-only verification — neither stwo-cairo nor
   stwo-gnark-verifier has a tool to do this. The existing
   `all_components_one_query_shape.json` fixture appears to have been
   hand-crafted or generated by a one-off script. Writing the extractor
   is ~half a day of Rust work + understanding stwo-circuits internals.
2. **Trusted setup gnark with the M1c shape** (~1h12m + ~€0.65 on GCP
   n2-highmem-8 — same procedure as `build/groth16/README.md`). New
   `pk_m1c.bin`, new `vk_m1c.bin`. **Different from the existing
   `vk.bin`**; pinning it in the kernel is a governance change.
3. **Reprove (solidity-compat)** through the new moulinette (~5m).
4. **Update kernel verifier** to accept the new VK (or test with VK
   passed as a parameter — `verify_moulinette_proof` already takes vk).

The Herodotus `NewVerifierChip` is fully parametric on `circuitData`
(no compile-time constants), and the 4 extra opcodes M1c uses are
individually unit-tested in `components_test.go`. So architecturally
the moulinette circuit *should* compile and prove for the M1c shape.
Not experimentally confirmed.

### Path B — bump stwo across the board

The cleaner fix is bumping `stwo-cairo` + `stwo-circuits` + `stwo` in
the kernel to a rev that supports modern Cairo 1+ shapes. This is a
much bigger refactor:

- Update the pins in `cairovm-verifier/Cargo.toml`.
- Re-derive the embedded `moulinette_vk.bin` and its keccak hash
  (governance change).
- Re-measure gas costs and re-calibrate the verification profiles.
- Re-do the moulinette gnark setup against the new circuit.

Probably the right long-term path but explicitly scoped as
**multi-week, not multi-session**.

## Methodological lessons (for future me)

1. **Update Cairo without checking stwo** = update a compiler without
   checking the runtime. Predictable mismatch. The "verified set" of
   pinned crypto libraries (stwo-cairo / stwo-circuits / stwo) is a
   unit; touching one without the others creates incoherence at the
   shape level. Either bump everything or use a Cairo version that
   matches the pin.
2. **"It compiles + proves" ≠ "it verifies".** Three independent
   verifiers exist in this stack (stwo's `verify_cairo`, kernel's
   `verify_fixed_cairo_circuit`, kernel's `verify_moulinette_proof`).
   Each has different requirements. A proof that one accepts may be
   rejected by another.
3. **Bug-fix tunnel vision.** I proposed re-setup four times in a
   single session, each time treating the previous failure as "the
   last bug". Each re-setup cost real €. I should have stepped back to
   ask "is this re-setup actually fixing the right thing?" at
   round 2, not round 5. Sister symptom: when the user pushes back
   on the same approach repeatedly, take the pushback as a signal
   that the framing is wrong, not that one more attempt will work.
