# Faithful port of MIR's interpret_one — the real deliverable, started

**Result:** `Proved (4 files) ✔` — `interpret_one ≡ step` for 14 opcodes
(`DROP`/`DUP`/`SWAP`/`PUSH`/`UNIT`/`CAR`/`CDR`/`PAIR`/`EQ`/`NEQ`/`LT`/`GT`/`LE`/`GE`).

This is qualitatively different from the model spikes: it attacks the three gaps
called out (faithfulness of code, faithfulness of semantics, spec validity).

## What makes it faithful

- **Real handler bodies**, copied verbatim from `contrib/mir/src/interpreter.rs`
  (same `pop!`/`push`/`drop_top`/`swap`/`get` calls, same per-opcode logic).
- **Surgical changes only**, each flagged `// SURGERY:`:
  1. `ctx.gas().consume(interpret_cost::X)?` → a `#[trusted]` gas boundary
     (functional correctness assuming sufficient gas; gas exhaustion is separate);
  2. `Rc<Self>` → `Box<Self>` in `TypedValue` (positivity — same as the Coq route);
  3. `BigInt`/`BigUint` → a `#[trusted]` `Mint` (`val: Int`).
- **Real `Stack<T>(Vec<T>)`** from `stack.rs` (top = rightmost; `get(0)` = top).
- **Authoritative reference**: `step` is anchored to the **Octez Michelson spec**
  (octez.tezos.com/docs/active/michelson.html), quoted per opcode — not a
  hand-rolled semantics.

## What it still does NOT do (honest boundaries)

- It is a **copy**, surgically edited — not the in-place crate. Verifying the crate
  in place is still blocked on the 2 upstream Creusot gaps (tuple `Clone` ICE,
  container recursion) — the wall map.
- It is a **subset** (14 opcodes, a `Value` subset); gas accounting and exact
  effect ordering are out (the gas boundary is trusted).
- `drop_top`/`swap01` are `#[trusted]` (wrap unspecced `Vec::truncate`/`<[T]>::swap`)
  — a small, honest stack-method boundary.

## Significance

Two of the three gaps are now genuinely closed: the **code is the real handler
logic**, and the **semantics is the authoritative spec**. The remaining gap is
coverage + in-place verification (the upstream-blocked part). The per-opcode cost
is now: copy the real arm, flag the surgery, add `step`/`wf` clauses anchored to
the spec — exactly repeatable across the ISA.
