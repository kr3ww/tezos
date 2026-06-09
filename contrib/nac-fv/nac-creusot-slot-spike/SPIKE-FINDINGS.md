# nac-creusot-slot-spike — findings

**Status: Proved (5 files) ✔ — no admits, no `#[trusted]`.**

First NAC/CRAC proof; M0 exit criterion of the NAC Creusot spec
(tezos-x `docs/nac-creusot-spec.md` § 6).

## What is proven (NAC-SLOT)

On the dispatch-slot machinery recopied from
`etherlink/kernel_latest/tezosx-journal/src/michelson_journal.rs:309-348`
(commit `968266fcd8`):

1. `push_dispatch_slot` appends exactly one empty slot (full frame condition).
2. `set_dispatch_result` — error cases as **iff**:
   `Err(NoSlot)` ⟺ no slot open; `Err(AlreadySet)` ⟺ top slot already holds a
   payload; on any `Err` the state is bit-for-bit unchanged. On `Ok(())`,
   exactly the top slot becomes `Some(bytes)` and every other slot is
   untouched (once-per-dispatch invariant).
3. `take_dispatch_result` — `Err(NoSlot)` ⟺ empty (then unchanged); otherwise
   returns exactly the top slot and pops exactly one element.
4. **LIFO round-trip lemma** (`dispatch_roundtrip`): push → set(b) → take
   returns `Some(b)` and restores the slot stack to its initial value,
   whatever its prior content — proven purely from the contracts above
   (the callee bodies are opaque to the lemma).

## Fidelity ledger (model → prod deltas)

| # | Delta | Risk |
|---|-------|------|
| P1 | `?`/`ok_or` → explicit `match` | none (same desugaring) |
| P2 | `last_mut()` → length check + `IndexMut` | none (definitionally equal); revisit if creusot-std gains a `last_mut` contract |
| P3 | struct narrowed to the one field the methods touch | audited: the slot methods read/write no other `MichelsonJournal` field |
| P4 | field made `pub`, derives + `Display`/`Error` impls dropped | spec-visibility only, no semantics |

## Notes for the next spikes

- Pearlite `<==>` chains with `==` need explicit parentheses; we used
  boolean `==` between propositions instead.
- Enum derives (`PartialEq`) pull a `DeepModel` requirement — drop them;
  Pearlite `==` is logical equality.
- Private fields cannot appear in public contracts ("cannot make
  transparent") — make spike-struct fields `pub`.
