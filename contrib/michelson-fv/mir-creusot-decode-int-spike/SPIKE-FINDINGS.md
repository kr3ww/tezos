# Spike: Axis-2 probe (Step B) — totality of the REAL `decode_int` loop

**Result:** `Proved (decode_int.coma) ✔` — the real `decode_int` loop is
**panic-free and terminates** (the no-stack-overflow / no-hang totality class),
with `bitvec` + `num-bigint` isolated as trusted leaves.

## What this is

The second Axis-2 step: a Creusot spec on the REAL `serializer/decode.rs:decode_int`
loop structure — the zarith integer decoder (a `loop` over a byte cursor with the
first-byte sign, continuation-bit, and `break`). This is the **first imperative-
loop proof** of the whole effort (everything before was `#[logic]`). The proven
property is **totality**: the function never panics (no out-of-bounds / overflow)
and the loop **terminates** (an explicit `#[variant]` over remaining input).

`decode_int` itself is **not trusted**. The patch is "bitvec → primitives": the
`bitvec`/`num-bigint` operations are isolated as `#[trusted]` leaves
(`bit` = `view_bits` + indexing; `BitAcc` = `BitVec`; `from_bytes_le` = num-bigint;
`BytesIt::next_ref` = the byte cursor). The loop control flow is faithful.

## Decision-gate findings

| | Step A (`validate_ann`) | Step B (`decode_int`) |
| --- | --- | --- |
| Main wall | slice patterns → **ICE** (byte matching) | **none** — no ICE, no vacuity |
| Imperative loop | (none) | `loop` + `#[invariant]` + `#[variant]` **translate and prove** |
| Trusted boundary | 4 stdlib wrappers | `bitvec` + `num-bigint` → 4 trusted leaves (small, characterised) |
| Verdict | bound proven | **totality (panic-free + terminating) proven** |

**Key result:** the real loop machinery — `loop`, `?`, `break`, mutable state
(`sign`/`first`/the accumulator), the `#[variant]` — is **digested cleanly** by
Creusot. The friction is exactly the two expected things: (1) the trusted leaves
(bitvec/bignum — the standard axiomatised boundary), and (2) supplying the loop
invariant + a well-formedness precondition. No ICE, no slice-pattern wall (there
is no byte pattern-match in the control loop).

## What closed the proof

`bitvec`/`num-bigint` → `#[trusted]` leaves; `BytesIt::next_ref` contract pins
"`Some` advances `pos` by 1 and preserves `data`; `None` only at end" (what the
variant needs); loop invariant `pos <= n` with `n = snapshot!(data.len())` and
`#[variant(*n - pos)]`. The last subgoal was the invariant's **base case** — the
function needed a faithful well-formedness precondition `#[requires(bytes.pos@ <=
bytes.data@.len())]` (the caller passes a cursor positioned within its slice).
This does not weaken totality and keeps `decode_int` non-trusted.

## Implication for the `decode_micheline` capstone

This confirms Step A's prediction on a real loop: **the Axis-2 walls are slice
patterns (byte matching), not imperative loops.** The `decode_micheline` work-list
loop is loops + mutable frame stack with no byte pattern-match in its control
flow, so it should translate cleanly; its difficulty is the **loop invariant**
(relating the frame stack to the recursive denotation — specified by slices
2d/2e), not the Creusot translation. The two Axis-2 prerequisites are now both
validated on shipping code: byte matching (Step A, patched) and the
loop/termination machinery (Step B).

## How to verify

```sh
cd mir-creusot-decode-int-spike && cargo creusot   # -> Proved (decode_int.coma) ✔
```
