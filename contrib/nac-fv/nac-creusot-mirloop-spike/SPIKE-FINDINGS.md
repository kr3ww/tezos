# nac-creusot-mirloop-spike — findings

**Status: Proved (15 files) ✔ — no admits, no `#[trusted]`, no
`#[allow]` hacks, no `todo!`.** The proven journal-revert restoration
guarantee, transported onto the MICHELSON interpreter's EXECUTION SHAPE:
a stack-machine stepper over an instruction list that drives a had-value
journal through frame open / sub-list run / commit-or-revert events. The
MIR-side twin of the revm `serve_iter` lift
(`nac-creusot-evmj-spike::theorem_a8_iter_frame_revert`). Closes the
SHAPE half of PM1's open "interpreters' op semantics" residue.

First-shot green: both the recursive warm-up and the iterative
explicit-stack interpreter proved on the first proof run, transposing the
evmj/iter spike's capital machinery (`undo_i` reverse fold,
`lemma_undo_split`/`lemma_undo_congr`, the stack-indexed `chain`
predicate) onto the Michelson had-value journal without a single solver
iteration.

## Theorems (and exactly what they do / don't cover)

- **`theorem_pm1_iter_frame_revert`** (the main result, MIR-side
  `theorem_a8_iter_frame_revert`): a failing `Crossing` — a `Failwith`
  or a bad-slot guard ANYWHERE inside the sub-list, at any nesting —
  closed by `revert_frame`, restores the WHOLE durable Michelson state
  EXACTLY (every slot, `state@ == old.state@`) and leaves the journal at
  its entry length, with the dispatch driven by the EXPLICIT FRAME STACK
  loop (prod's `run_interp_driver` shape), NOT recursion. For ANY
  instruction list, any state, any fuel.
- **`theorem_pm1_rec_frame_revert`** (warm-up): the same statement with
  a direct-recursion interpreter `interp`. A green recursive lift on its
  own already closes meaningful ground; the iterative form is the
  prod-faithful shape.
- **`interp_iter`** (the load-bearing function): the iterative step loop
  over an explicit `Vec<Level>` frame stack — push on `Crossing`, pop on
  list-end (`Nil`, → `commit_frame`) / `Failwith` (→ `revert_frame`),
  fuel exhaustion runs an UNWIND loop reverting every still-open frame
  (the OOG cascade). Carries the **replay capital** as a loop invariant:
  the journal suffix the run appended, reverse-replayed, restores the
  entry state — threaded through the **stack-indexed `chain` predicate**
  (each level's journal segment reverse-replays its ghost entry state
  into the level below, down to the run's entry state at the base).
- Supporting machinery: `MirJournal::{write, checkpoint, commit_frame,
  revert_frame}` (the had-value journal + frame protocol); `undo_i` (the
  reverse-replay denotation of the revert drain); `lemma_undo_split`
  (fold composition — the algebra behind commit-keeps-entries),
  `lemma_undo_congr` (`undo_i` reads only its range), `lemma_chain_congr`
  (the chain survives appends above the top checkpoint).

### Scope: SHAPE, not DENOTATION (mandatory caveat)

This spike proves the interpreter's FRAME / REVERT PLUMBING carries the
restoration guarantee — what the stepper does AROUND op effects (open a
frame, run a sub-list, commit or drain-revert), on prod's stack-machine
shape. It does **NOT** model Michelson's actual opcode DENOTATIONS:
arithmetic, stack typing, the `IStack` discipline, gas costs, the
typechecker. The only op effect modeled is `Write(slot, val)` to the
durable state — the journalled-effect primitive. `Crossing` models a
frame-opening control-flow event (a CRAC cross-runtime call, or any
`Open*` sub-block whose failure triggers `revert_frame`); `Failwith`
models the `FAILWITH` opcode as "fail the current list".

The claim is precisely: **the journal-revert guarantee survives
transport onto the stack-machine interpreter SHAPE.** The remaining
half — that each real opcode's state effect is journalled with its
had-value (so the `undo_i` fold actually restores prod's durable
storage) — stays a NAMED RESIDUE: **PM1-DENOTE**.

### Why the had-value (`set`) fold, not the `ints` lift

The revm spike needed the `Seq<Int>` `ints` view because
`BalanceTransfer`'s undo is inverse ARITHMETIC (`from += amt; to -=
amt`), carrying a no-overflow obligation (`wf_i`). Here the only op is a
had-value `Write`, whose undo is a pure `set` to the recorded prior
value — never out of u64 bounds. So the whole undo algebra lives at
`Vec<u64>` / `Seq<u64>` level with **NO `ints` view and NO `wf_i`
predicate**, dropping an entire layer of the evmj proof. This is also
FAITHFUL: the Michelson durable-state restore IS a snapshot write-back
(prod `store_move`), a had-value restore — not arithmetic.

## Fidelity ledger (prod file:line at commit `92c762837e`)

1. **Interpreter loop shape — `contrib/mir/src/interpreter.rs:827-895`.**
   Prod's `run_interp_driver` is a stack machine: an explicit
   `Vec<InterpFrame>` worklist popped in a `while let Some(frame) =
   frames.pop()` loop (`:847`), each `InterpFrame::NextInstr { block,
   idx }` walking an instruction slice by `idx` (`run_done_until`,
   `:820-838`: `loop { if idx >= instrs.len() { return Ok(None) } ;
   interpret_step(&instrs[idx], …)? ; idx += 1 }`); control flow
   (`Open*` arms) pushes sub-block frames. **Modeled** as `interp_iter`'s
   `cur: Box<MirProg>` + `stack: Vec<Level>`: the `MirProg` cons-list is
   the instruction slice walked by stepping `cur` to `rest`; `Crossing`
   pushes a `Level` (the resumed parent `NextInstr` + its checkpoint).
   Fidelity delta: prod's `idx`-into-slice is modeled as cons-cell
   stepping (`.len()` variant for logic recursion); prod has many
   `InterpFrame` variants (`AfterDip`, `LoopBody`, `IterMap`, …) — we
   model only the frame-open/close family that touches the journal.
2. **CRAC frame open around interpretation —
   `etherlink/kernel_latest/tezos_execution/src/lib.rs`
   `cross_runtime_transfer`, `checkpoint` at `:1340-1344`** (`journal
   .michelson.checkpoint(tc_ctx.host, &world_state)`), then `transfer(…)`
   runs and the caller commits on success / reverts on failure.
   **Modeled** as `Crossing(body, catch)` → `j.checkpoint()` then run
   `body` then `commit_frame`/`revert_frame`. The
   frame-around-interpretation shape, also modeled by the mirtrig/atom
   spikes; reused here.
3. **Frame protocol — `etherlink/kernel_latest/tezosx-journal/src/
   michelson_journal.rs`.** `checkpoint` (snapshot the subtree, record
   the revert target / `snapshot_watermark`, no state mutation),
   `commit_frame` (drop the frame's snapshots, KEEP durable state and the
   journalled effects), `revert_frame` (restore durable storage from the
   watermark snapshot). **Modeled** index-only: `Ckpt { journal_i }` is
   the watermark; `revert_frame` truncates the journal to the watermark
   and reverse-replays the drained had-values (`undo_i`). The snapshot
   REGION machinery (the `store_copy`/`store_move` two-region store,
   `indexed_path` injectivity) is proven verbatim in
   `nac-creusot-atom-spike/src/twin.rs`
   (`MichelsonJournalModel::{checkpoint, commit_frame, revert_frame}`);
   THIS spike reuses the *shape* and proves the restoration ALGEBRA on a
   had-value journal — the way the EVM-`JournalInner` half does in the
   evmj spike (the parent's drain replays THROUGH a committed child's
   entries, `lemma_undo_split` + `lemma_undo_congr`).
4. **`drain(..).rev()` recopied as a pop loop** (`revert_frame`'s while
   loop) — same traversal order (last entry first); `Vec::pop`'s
   creusot-std contract gives the popped-entry identity (`e ==
   j0[len-1]`, asserted through the subsequence invariant).
5. **Durable state collapsed to one flat `Vec<u64>` slot region** — the
   restore algebra is per-slot and path-blind, so the collapse loses no
   revert structure; the world-state subtree shape is fine print (same
   class as the atom-spike's two-region abstraction PJ1).
6. **Out of scope (named residue PM1-DENOTE)**: every real opcode's
   denotation (arithmetic, stack typing, gas, the typechecker); that
   each real state effect is journalled with its had-value. The CRAC
   receipt lists, origination index, and child-address rollback are
   modeled in the atom spike, not re-proved here (orthogonal to the
   durable-state restore SHAPE).

## Solver lessons

- **The `set`-based fold needs no `ints` lift when the op alphabet has
  no arithmetic.** Dropping `ints`/`wf_i`/`ok1` and keeping the state a
  `Vec<u64>` with a pure-`set` `undo1` removed an entire proof layer AND
  removed the no-overflow obligation from `revert_frame`,
  `chain`, and every loop invariant — the iterative proof's invariant
  shrank by one conjunct per level (no `wf_i(...)` clause). For a
  had-value-only journal (the Michelson durable-state restore shape),
  this is the right encoding.
- **First-shot green confirms the evmj/iter hop pattern transposes
  verbatim**: after every index assignment bridge with
  `proof_assert!(state@.ext_eq(old.set(i,x)))`; assert the popped-entry
  identity through the subsequence invariant; at frame boundaries
  instantiate `lemma_undo_split` + `lemma_undo_congr` and assert the
  fully-instantiated chain implication (`chain(s,j1,..) ==>
  chain(s,j2,..)`) right after `lemma_chain_congr`; re-assert the EXACT
  loop invariant (`chain` + the top-level bridges) as the last hop of
  every arm in the freshest borrow's terms. None of these needed
  per-goal `time` bumps — the default `time: 10` in why3find.json
  sufficed for all 15 goals.
- **Moving out of the boxed program avoids a mutually-recursive program
  clone.** `match *cur { MirProg::Cons(instr, rest) => … }` moves
  `instr: MirInstr` and `rest: Box<MirProg>` out by value, so `Crossing`
  can push `rest` as the level's continuation and run `body` directly —
  no `clone_prog`. A `clone_prog`/`clone_instr` pair over the
  `MirInstr`/`MirProg` mutual recursion would have needed mutual
  `#[variant]` clauses (creusot rejects recursive program fns without
  one); the by-value move sidesteps it entirely (mirrors evmj's
  `ProgE::Write(slot, v, k) => … k`).
