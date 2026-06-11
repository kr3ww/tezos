# nac-creusot-journal-spike — findings

**Status: Proved (29 files) ✔ — no admits, no `#[trusted]`.**

The M2 journal layer of the NAC Creusot spec: the snapshot/checkpoint
state machine of `MichelsonJournal`
(`tezosx-journal/src/michelson_journal.rs`, commit `968266fcd8`), proven
against a two-region reference store.

## What is proven

- **The A1 store, as a reference implementation** (no `extern_spec`, no
  `#[trusted]`): `user` region (durable world subtrees) + `snaps` region
  (snapshot slots), with `snap_copy` / `snap_delete` / `snap_move_back` /
  `user_write` fully specified and proven. A1 becomes "the rollup host
  behaves like this store".
- **NAC-J1** — `push_external_checkpoint` records exactly the
  (watermark, receipt-count, origination) boundary; the INV-J stack-shape
  invariant is preserved by every method.
- **NAC-J3** (the atomicity core) — `revert_frame` with a **total
  contract**: checkpoint popped, origination index rolled back, the
  frame's pending receipts migrated to `backtracked` order- and
  seq-preserving with every status `Backtracked`, **`failed` untouched
  (the H-0173 clause)**, and the durable subtree restored from the
  watermark snapshot with everything else framed. The Michelson-side
  `checkpoint` / `checkpoint_revert` / `checkpoint_commit` carry the
  same-style contracts.
- **NAC-J4** — `commit_frame`: receipts and origination kept, snapshot
  scratch dropped down to the parent-revert boundary (the asymmetric
  `wm` vs `wm+1` drain rule is in the contract).
- **NAC-J5** (modeled receipts) — `claim_receipt_seq` monotonicity with
  the A4 resource bound as an explicit precondition; tag sortedness
  (pending/failed), pairwise distinctness (backtracked), and three-way
  cross-list disjointness preserved everywhere.
- **H-0189, twice**: the `unwrap_or(default)` fallback is *part of the
  total contracts* (no silent absorption), and
  `theorem_h0189_unbalanced_revert_wipes` pins its blast radius — an
  unbalanced `revert_frame` wipes **all** pending receipts to
  `backtracked`, zeroes the origination index, consumes every snapshot
  and rolls the world back to snapshot 0.
- **The snapshot-path-constancy constraint, shown load-bearing** —
  `theorem_multi_path_revert_gap`: if two CRACs in one EVM frame snapshot
  **different** subtrees (each committed Michelson-side, which keeps its
  snapshot for the parent), `revert_frame` restores the first subtree and
  **silently keeps the second subtree's in-frame writes** (its snapshot is
  deleted unrestored). Companion to battle-test **H-0122** (refuted: prod
  account state lives under the single root `/tez/tez_accounts`):
  the hazard is unreachable today because every production
  `journal.michelson.checkpoint` call goes through
  `TezosRuntimeContext::from_root(TEZ_TEZ_ACCOUNTS_SAFE_STORAGE_ROOT_PATH)`
  (`tezosx-tezos-runtime/src/lib.rs:617,1007`, `view.rs:178`; the
  `ETHERLINK_SAFE_STORAGE_ROOT_PATH` contexts are `#[cfg(test)]`-only) —
  but the constancy is **implicit**: introducing a second snapshot root
  within a frame would break EVM revert atomicity exactly as the theorem
  shows. Recorded as assumption AJ8.
- **J-COMPOSE, at arbitrary nesting depth** —
  `theorem_jcompose_frame_revert`: open a frame, run **any** well-nested
  trace of CRACs and sub-frames (committing or reverting, in any mix,
  any depth), revert the frame ⟹ the constancy path is back to its entry
  value byte-for-byte, no other user path moves, receipts and origination
  untouched. Built on the **`frame_capital`** invariant (see below) with
  a fuel-recursive interpreter over a Box cons-list trace whose contract
  is its own induction hypothesis (no loop invariants). Crucially, the
  `checkpoint_commit`/`checkpoint_revert` **caller-discipline
  preconditions are discharged by proof** inside the harness — last
  session's hand-audited claim is now machine-checked within the model;
  what remains assumed is only REVM's structural frame balance.
- **NAC-ORIG** — origination-address uniqueness, with the address modeled
  as the (operation-hash seed, index) pair (A2 made structural):
  `lemma_live_children_unique` (no two live children share an address);
  `theorem_orig_index_reuse_after_revert` (**H-0095**: a reverted frame
  frees its indices and the next origination reuses the SAME address —
  proven safe because the revert also dropped the previous child's record
  and, by NAC-J3, its durable state); `theorem_f0017_same_seed_collapse`
  (**F-0017** reduced to seed reuse: equal operation hashes — e.g. the
  `Default` 32-zero hash — collide children at equal indices);
  `theorem_distinct_seeds_distinct_children` (cross-op uniqueness reduces
  to seed-derivation uniqueness, PJ8).
- **US-1, as a theorem** — `theorem_us1_catch_restores_world`:
  the ∀-quantified version of prod's
  `test_us1_evm_calls_mich_failwith` unit test (push frame → checkpoint →
  write → FAILWITH-revert → catch-commit ⟹ the world subtree is back
  byte-for-byte, receipts and origination untouched) — for every initial
  state and every written value, not one fixture.

## Spec discoveries (found by the proof, validated against downstream prod code)

0. **`frame_capital` — the design's load-bearing invariant, written down
   for the first time.** Inside an open frame (watermark `wm`, entry
   value `v` of the constancy path): either nothing was snapshotted in
   this frame era and the live value still *is* `v`, or the watermark
   snapshot holds `v`. Every journal operation preserves it; `revert_frame`
   restores `v` from either branch. Two non-obvious corollaries the proof
   needed: (a) `commit_frame`'s asymmetric drain rule (keep the `wm` slot
   when a parent exists) is **not** an optimization — it is what *funds
   the parent's capital* when the parent's first snapshot was taken by a
   committed inner frame; (b) the first CRAC of a frame era snapshots the
   frame-entry value precisely because Michelson state is only ever
   written inside CRAC pairs (EVM writes live in the separate EVM
   journal) — a cross-component assumption nowhere stated in prod.

1. **INV-J2 was wrong in the spec.** "seq tags strictly increasing within
   each list" is FALSE for `backtracked`: nested reverts migrate receipt
   groups out of order (inner frame's receipts first, outer's — with
   smaller seqs — later). Corrected invariant: pairwise-**distinct** for
   `backtracked`, sorted for `pending`/`failed`.
   **Validation (2026-06-10, is this correction masking a prod bug? — no):**
   the unique consumer `drain_pending_crac_receipts`
   (`kernel/src/apply.rs:341-385`) concatenates
   `failed ++ backtracked ++ pending` and **explicitly
   `sort_by_key(seq)`s** (`apply.rs:356`); its doc comment states bucket
   order ≠ execution order and the sort is what recovers it. So prod never
   relies on per-list sortedness of `backtracked`; what it *does* rely on
   is tag **distinctness** for the sort to be deterministic — exactly the
   invariant this spike preserves everywhere.
2. **`checkpoint_commit`/`checkpoint_revert` preserve INV-J1 only under a
   caller discipline**: the committed/reverted index must not undercut
   the newest external checkpoint's watermark. The proof makes it an
   explicit `requires`.
   **Validation (2026-06-10, does any prod call site violate it? — no):**
   the trio has exactly one production call site,
   `cross_runtime_transfer` (`tezos_execution/src/lib.rs:958-1023`),
   where the index is taken and committed/reverted **lexically in-scope**
   (recursive inner CRACs nest strictly); and the external-checkpoint
   trio is driven only by REVM's frame hooks
   (`revm/src/journal.rs:319-348`), which pair checkpoint/commit/revert
   LIFO by construction. The combined stack is therefore well-nested, so
   the watermark can never exceed a later Michelson checkpoint index.
   The `requires` documents a real structural guarantee — it does not
   mask a bug. (Both validations are code-review facts at commit
   `968266fcd8`, not machine-checked; discharging the discipline inside
   the model via a well-nestedness harness is the J-COMPOSE work item.)

## Fidelity ledger (model → prod deltas)

| # | Delta | Risk |
|---|-------|------|
| PJ1 | one prefixed store (`indexed_path(depth, path)`) → two-region store | sound iff `indexed_path` separates the regions injectively — true by construction; prefix-overlap hazards (INV-J3) deferred |
| PJ2 | snapshot path stored in the entry → entry position (slot `i` = `indexed_path(i, ·)`) | equal by the push/pop-only discipline (positions never shift) — this *is* INV-J3, baked in |
| PJ3 | `AppliedOperation` receipt tree → flat status (`Applied/Failed/Backtracked`); `backtrack_receipt`'s tree walk → status overwrite | per-node statuses (`Skipped`, nested internals) out of scope |
| PJ4 | `drain(..)` iterators → order-preserving copy loop + pop-shrink / back-to-front delete loops | final state equal; deletion order differs (distinct slots) |
| PJ5 | `checked_add().expect()` on the seq counter → explicit `requires` (A4: < 2⁶⁴ receipts) | same guard, panic made a proof obligation |
| PJ6 | host I/O errors (`RuntimeError`) not modeled; `checkpoint` requires the copied path present | prod propagates host errors (kernel-fatal); error path carries no journal semantics |
| PJ7 | `(wm + 1).min(len)` → branch on `wm < len` | avoids the usize-overflow VC; same value everywhere reachable |
| PJ8 | `operation_hash` → opaque `u64` seed; the prod seed derivation `blake2b(crac:<block>:<crac_id>)` (`tezosx_journal.rs:227`) and its per-(block, CRAC-ID) uniqueness are not modeled | cross-op uniqueness is proven *relative to* distinct seeds; the derivation is one short hash of distinct inputs (A2) |
| PJ9 | per-origination counter increment + explicit `live_children` record; prod batches the counter via `set_origination_index` per call and "records" children as their own durable storage | same indices; the record models exactly what the snapshot revert erases (`michelson_journal.rs:409-417`) |
| AJ8 | snapshot-path constancy per frame era (assumed in prod, not enforced) | held by construction today (single `TEZ_TEZ_ACCOUNTS` root at every prod `checkpoint` site); `theorem_multi_path_revert_gap` proves what breaks without it |

Not yet covered: `take_pending_alias_origination_internals` (alias
origination internals drain), NAC-GAS-2, NAC-ALIAS.

## Notes

- `Vec::pop`'s creusot-std contract is two-sided
  (`new == old.subsequence(0, len-1)` **and** `old == new.push_back(x)`)
  — but Why3's `s[a..b]` is underspecified outside bounds, so shrink
  loops need an explicit `len ≤ old_len` invariant or the subsequence
  *length* axiom never fires and `ext_eq` dies on the length conjunct.
- Multiple `impl` blocks for one type land in separate
  `impl_<Type>_<k>/` verif directories.
- `Vec::is_empty` has no terminates contract — use `len() == 0`.

## 2026-06-11 — fidelity-audit ledger addition

PJ10: `checkpoint_revert` carries `requires checkpoint_index < snapshots.len()`;
prod is total (out-of-range would still pop the TOP snapshot and store_move
it). Unreachable at the single prod call site; narrowing now documented.

## 2026-06-12 — twin-chain audit ledger additions

- PJ11: the `dispatch_result_slots` machinery (prod :306-348, field :101)
  is OUTSIDE the model — benign for the frame contracts (prod's frame
  functions never touch the slots; the slot spike covers them), but
  ATOM-1's "journal restored" silently excludes that state. Now documented.
- Call-site note: `cross_runtime_transfer` has drifted to ~:1017-1130
  (checkpoint :1047, commit :1079, revert :1089/:1110), and there is a
  SECOND, unpaired `journal.michelson.checkpoint` in `ensure_alias`
  (`tezosx-tezos-runtime/src/lib.rs:1062`) whose index is discarded —
  never committed/reverted Michelson-side; cleanup defers to the frame's
  commit_frame/revert_frame. It cannot violate the proven discipline
  preconditions (it never calls commit/revert) and behaves like an
  immediately-committed CRAC, but the "lexically in-scope, well-nested"
  validation argument as previously written did not cover it.
- A1 fine print made explicit: the proof leans on `store_move/copy`
  REPLACING the destination subtree (merge semantics would let
  frame-created keys survive a revert), on `indexed_path` injectivity
  (true today by inspection, unproven), and says nothing about runs where
  a host op errs mid-drain (journal/host desync — PJ6's sharpest edge).
