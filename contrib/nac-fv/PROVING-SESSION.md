# Proving session — prepared targets (refreshed 2026-06-13)

State: 16 spikes, ~310 proof files, zero ✘. Burn-down: 26 closed /
3 open / 7 standing. The three remaining OPEN residues:
1. **PM1 op semantics + A13 interpreter half** (converging) — model
   what revm/MIR DO between frame events; the heavyweight chantier.
   MIR-side shape lift (the Michelson interpreter's loop) is the
   tractable first slice.
2. **GAS-2 GET/view tier** — extend the accept spike to the view path
   + nested `start_milligas(remaining)` (`lib.rs:1143`); same protocol
   shape, half-day grade.
Agent-driven spikes WORK (accept 7✔ + rcptbuild 13✔ both green with
the encoding-rules prompt): use the same recipe (own crate, no
commits, full lessons injected).

**Pin status**: re-grounded on master `92c762837e` (+180 commits,
2026-06-12) — every machine-checked claim HOLDS; `michelson_journal.rs`
unchanged. WATCH LIST from the drift (re-ground before relying on the
old facts): **L2-1408** fake-tx rewrite (static-only ops emit NO fake
tx; envelope fields dropped); **CRAC-tagged internals exempt from the
Michelson storage-fee burn** (`burn_pass` — re-state any
burn-completeness claim, H-0125-adjacent); `CracId::mock` deposit
origin flip; delegated-storage-cost channel dormant (**L2-1519**);
`upgrade_alias_implementation` unwired (**L2-1530**).

Queued work for the next `cargo creusot` session, cheapest-first. Spec
anchors refer to `tezos-x/docs/nac-creusot-spec.md` (dashboard = current
truth). Rules: no admits, no `#[trusted]`; record every forced invariant
in SPIKE-FINDINGS + the dashboard + the § 6 Log in the same session
(invariants AT proof time — I-13/14/15 lesson).

Everything from the 2026-06-11 queue is DONE (alias round-trip, dust
corollary, NAC-EVT, M3 S0–S2-full), plus since then: ATOM-5/6/7/8 (the
(c) independence clause closed at model level), the evmj spike (A8\*
EVM half, both undo shapes), the glue spike (three-half composition
order), A14/A15 named.

## 1. PM1 increment — the ITERATIVE frame stack — DONE 2026-06-12 (19 ✔)

Proven in one session (`serve_iter` + `theorem_a8_iter_frame_revert`);
the design decisions below all held; ADDITIONAL lesson: proof_assert
lemma hops only instantiate conclusion-bound spec variables — see the
evmj SPIKE-FINDINGS. PM1's remaining gap: the interpreters' op
semantics. Next-session candidates: items 2-4 below, or the MIR-side
analog of the shape lift (the Michelson interpreter's loop).

### (original design notes, validated)

Prod's handler runs an iterative loop with an EXPLICIT frame stack, not
the spikes' recursion — the main remaining SHAPE gap of PM1. Target:
`serve_iter` over the evmj journal — a loop with
`stack: Vec<(Box<ProgE>, bool, Ckpt, Snapshot<Seq<Int>>)>` (ghost entry
state per level), proving the SAME `theorem_a8_ej2_frame_revert`.

- Key invariant: the stack-indexed capital chain. Design decisions
  (settled by a draft exercise 2026-06-12):
  - define `chain` RECURSIVELY over the stack seq (from the top), not
    as a quantified predicate — push/pop become one definitional
    unfold, and the congruence lemma (journal extended above the top
    checkpoint) is a structural recursion calling `lemma_undo_congr`
    per level, exactly the `undo_i`-lemma pattern that proves well.
  - guards (slot bounds, balance check) must propagate as
    `cur = Fail`, NOT early-return: a direct `return Rev` would skip
    the stack unwind and leave the state unrestored.
  - fuel: decrement once per iteration (variant = `steps`); depth
    invariant `j.depth == d0 + stack.len()` + `depth + steps ≤ MAX`
    feeds `checkpoint`'s precondition.
  - fuel exhaustion breaks into an UNWIND loop (revert every open
    frame — the OOG cascade), with the same chain invariant.
  - two exit shapes: `Ok`/`Fail` with empty stack return the total
    capital (journal may exceed entry length — same contract as
    `serve_e`); unwind returns with journal truncated to entry.
- Risks: `Vec<Level>` with a `Snapshot<Seq<Int>>` ghost field (deref
  syntax `*stack@[i].entry` in pearlite to confirm).
- Fallback: bound the stack depth structurally (prod's 1024 cap) if the
  unbounded chain fights.

## 2. evmj flag-only entries — DONE 2026-06-12 (21 ✔)

Extend `EntryK` with the metadata entries (AccountWarmed/Touched/
Created flags, NonceBump's `saturating_sub`) — each has a trivial undo;
the value-state theorems are untouched, the alphabet residue of A8\*
closes. Mostly contract work; the spurious-dragon PRECOMPILE3 special
case in AccountTouched's revert needs a ledger note (state-dependent
skip).

## 3. Disjointness review — DONE 2026-06-12 (§7 A8* row, every claim file:line)

One sitting with master: the michelson durable subtree (`/tez/…`),
revm's `EvmState`, and the layered side queues never alias. Each write
site listed with its path/keyspace; lands as a § 7 row update with
file:line, NOT a spike.

## 4. Self-transfer — ADJUDICATED 2026-06-12: prod-faithful exclusion (transfer_loaded short-circuits, inner.rs:438-445)

Drop the `from != to` requires on `transfer` (the undo algebra already
handles it — nested-set semantics); check prod's transfer call sites
for whether self-transfer reaches `BalanceTransfer` entries at all.

## Toolchain reminders

- `cargo creusot` per spike; success prints `Proved (N) ✔` with no `✘`.
- Diagnosis loop: `why3find prove -X <file.coma>` prints the failing
  TASK — needs `~/.local/share/creusot/bin` in PATH (cvc4/cvc5 live
  there; without them, phantom failures). `-s` + why3session.xml for
  leaf names; proof.json null-child for positions.
- Encoding rules (hard-won): no Int → machine-int construction in
  Pearlite — lift folds to `Seq<Int>` (`ints` view + get lemma);
  index-assignment yields pointwise facts, bridge with `ext_eq` to the
  literal `set` term; logic-lemma axioms import only into modules that
  REFERENCE the lemma; materialize deep case-splits (match in lemma
  bodies / match-formed `proof_assert!`); guard hops with the ensures'
  premise; concat indexing in subtraction form.

## After the session (dashboard-first)

For every green theorem: update the spike's SPIKE-FINDINGS.md, the spec
status table + property body + § 7 rows, APPEND a § 6 Log entry with an
explicit `[tag]`, rebuild `nac-creusot-spec.html`, refresh the in-tree
HTML copy here, commit both repos, worktree PR (fetch origin FIRST).
