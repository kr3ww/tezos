# Creusot spike — H5 / A14: `ensure_alias`'s durable writes are journaled

**Date:** 2026-06-14
**Audit hole:** H5 — `ensure_alias` (`tezosx-tezos-runtime/src/lib.rs:995`) is a
**second durable writer** on the cross-runtime path (besides
`cross_runtime_transfer`). The audit asked: are its writes covered by a journal
snapshot, or can one land in A14's open-to-snapshot window (predating the
snapshot, so `revert_frame` would silently keep it)?

**Verdict:** `Proved (5 files) ✔` — no `✘`, no admits, **no `#[trusted]`** in
`src/lib.rs`.

## What the real `ensure_alias` does (branch by branch)

- **Branch 1** (`get_origin_at == Some(Alias)`, `:1050`): early return at `:1051`
  — **before** the checkpoint, **no durable write**.
- **Native** (`:1053`): returns `Err` — **no durable write**.
- Otherwise it takes its **own** Michelson checkpoint at `:1062`
  (`journal.michelson.checkpoint(host, &world_state)`) — capturing the snapshot
  **before** any write — and only then:
  - **Branch 2** (forwarder exists, `:1074`): one durable write `set_origin_at`
    (`:1079`), **after** the checkpoint.
  - **Branch 3** (full materialization, `:1083`): `init_alias_implementation`
    (`:1093`) + `originate_contract` (`:1172`) + the `Origin::Alias`
    classification — all **after** the checkpoint.

The checkpoint at `:1062` is *unpaired* inside `ensure_alias`: its journal
entries stay on the **shared** `journal.michelson`, so the enclosing CRAC frame's
`revert_frame` drains/undoes them on failure (`:1194` comment). So the alias
writes are journaled into the SAME journal that the frame reverts — not a
separate, un-revertible channel.

## What is proved

Faithful to the branch structure (`Aliasing { durable: Vec<i64>, checkpointed:
bool, snap: Vec<i64> }`; `checkpoint` / `write` / `revert` model `:1062` /
`set_origin_at`+`originate` / `revert_frame`):

1. **Journaling discipline (no un-journaled writer).** `write` carries the
   precondition `self.checkpointed`. Every `write` call in every branch
   discharges it — so by construction no durable write can occur before the
   checkpoint.
2. **A14 window (`ensure_alias`).** Stated unconditionally:
   `checkpointed ⟹ snap@ == entry` — if the checkpoint was taken, its snapshot
   equals the entry durable state (no write lands in the open-to-snapshot
   window); and `¬checkpointed ⟹ durable@ == entry` — the no-checkpoint path
   (Branch 1) writes nothing.
3. **Revert safety (`ensure_alias_then_revert`).** Running `ensure_alias` then
   reverting (the failure path) restores the durable store to the entry state
   exactly (`(^state).durable@ == entry`): the second writer's durable effect
   cannot survive a revert — no atomicity hole.

## Verify

```
cd contrib/nac-fv/nac-creusot-alias-journal-spike
eval $(opam env --switch=/home/saroupille/.local/share/creusot --set-switch)
export PATH=$PATH:$HOME/.cargo/bin:$HOME/.local/share/creusot/bin
timeout 1800 cargo creusot 2>&1 | tail -6
# → Proved (5 files) ✔
```

## Tier / fidelity

Tier B (non-erasing recopy): durable store as a flat cell vector; the journal
snapshot as a captured copy of the had-values; the `checkpointed` flag witnesses
A14's window discipline. The generic `revert_frame ≡ restore(snapshot)` round
trip is also machine-checked here (executable copy loops, no clone, no trusted) —
the new content over `nac-creusot-journal-spike` is that the snapshot
`ensure_alias` captures **is** the entry state, so the round trip lands on entry.
The literal wiring to the real `ensure_alias` body is MIR-UNIFY-class work
(Tier A).

## Effect on H5 / A14

H5 (the "second un-journaled durable writer" hole) is **closed at model
fidelity**: every `ensure_alias` durable write is journaled, the snapshot
predates every write, and a revert restores the entry state. A14 remains a
**review-grounded named assumption** for the *whole* cross-runtime path (this
spike covers the alias writer specifically, faithfully to master `:995-1208`).
