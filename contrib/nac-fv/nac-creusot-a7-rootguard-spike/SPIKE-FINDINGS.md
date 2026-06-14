# Creusot spike — A7: a root-guarded checkpoint makes single-root-per-frame hold by construction

**Date:** 2026-06-14
**Assumption:** A7 (dashboard `#row-a7`) — the weakest item gating NAC-ATOM-1:
*every `journal.michelson.checkpoint` within one EVM frame targets the same
subtree.* It holds today only **by multi-call-site convention**:
`checkpoint(from_path)` (`tezosx-journal/src/michelson_journal.rs:449`) takes the
snapshot root as a **free parameter**, and ≥2 callers
(`cross_runtime_transfer` `tezos_execution/src/lib.rs:1343`, `ensure_alias`
`tezosx-tezos-runtime/src/lib.rs:1062`) pass `context.path()` without a guard.

**Verdict:** `Proved (5 files) ✔` — no `✘`, no admits, **no `#[trusted]`**.

## Why A7 is load-bearing (the real `revert_frame`, `michelson_journal.rs:433-441`)

On a frame revert the journal:
1. `store_delete`s every snapshot **above** `watermark+1` — discards their
   backups **without restoring** them (`:436-438`); then
2. `store_move`s back **only** the snapshot at `watermark` (`:439-441`).

So if a frame took checkpoints at **two different roots**, only the watermark
root is restored and the second root's writes **survive the revert** — the A7
gap (`theorem_multi_path_revert_gap` proves the negative).

## What is proved

Faithful model: `Journal { durable: Vec<i64>, snapshots: Vec<(usize, i64)> }`;
each "root" is one restorable unit (faithful to `store_move` restoring a whole
subtree atomically); `checkpoint` = `store_copy` (push `(root, durable[root])`,
no durable write); `revert_frame` recopied verbatim (discard above
`watermark+1`, restore the `watermark` snapshot).

1. **`revert_frame` mechanism theorem.** After `revert_frame(watermark)`, the
   stack shrinks to `watermark` and the durable store has exactly the watermark
   snapshot's root restored to its recorded backup — `durable.set(root, backup)`
   — every other root left as-is.
2. **A7 by construction (`guarded_frame_reverts_to_entry`).** A top-level frame
   that checkpoints root `r`, writes under `r`, takes a **guarded** second
   checkpoint (precondition `second_root == r` — the lint's guard), writes again,
   and reverts — restores `durable` to its **frame-entry value exactly**. A7 is
   no longer assumed: single-root-per-frame is enforced by the guard.
3. **The gap (`unguarded_two_roots_keeps_second`).** The same frame WITHOUT the
   guard, second checkpoint at a different root `b` with a write under `b` —
   `revert_frame` restores only `r`; **`b`'s write survives** (`durable[b] == v_b`
   after revert) and durable does NOT return to frame-entry. This is precisely
   what A7 forbids and the guard prevents.

## Verify

```
cd contrib/nac-fv/nac-creusot-a7-rootguard-spike
eval $(opam env --switch=/home/saroupille/.local/share/creusot --set-switch)
export PATH=$PATH:$HOME/.cargo/bin:$HOME/.local/share/creusot/bin
timeout 1800 cargo creusot 2>&1 | tail -6
# → Proved (5 files) ✔
```

## Effect on A7

A7's residual shrinks from "an **unverified cross-call-site semantic invariant**
(which roots all the callers pass)" to "**is the guard present in `checkpoint`?**"
— a one-line **structural lint** (`LINT-A7`: record the open frame's root on the
first checkpoint, reject a divergent root on subsequent ones). The spike proves
that guard is *sufficient*: with it, the single watermark restore covers the
whole frame, and revert is exact. Without it, the gap is real (proved). So the
honest discharge path is: **land `LINT-A7`** → A7 becomes by-construction.

The literal wiring of the guard into the production `MichelsonJournal::checkpoint`
is a small code change (Tier-A-class for the *binary* proof, but the lint is the
pragmatic, shippable discharge). This spike validates the lint's design.
