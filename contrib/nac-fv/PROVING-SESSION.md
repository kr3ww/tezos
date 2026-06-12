# Proving session — prepared targets (refreshed 2026-06-12)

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

## 1. PM1 increment — the ITERATIVE frame stack (~1-2 days, research-grade)

Prod's handler runs an iterative loop with an EXPLICIT frame stack, not
the spikes' recursion — the main remaining SHAPE gap of PM1. Target:
`serve_iter` over the evmj journal — a loop with
`stack: Vec<(Box<ProgE>, bool, Ckpt, Snapshot<Seq<Int>>)>` (ghost entry
state per level), proving the SAME `theorem_a8_ej2_frame_revert`.

- Key invariant: the stack-indexed capital chain — for levels
  `0..k` with checkpoints `c_0 ≤ … ≤ c_k ≤ len`:
  `undo_i(ints(state), j, c_i, c_{i+1}) == entry_i` chained, plus the
  matching `wf_i` chain.
- Risks: `Vec<Snapshot<…>>` ghost payloads; quantified invariant over
  stack levels (use index-natural quantifiers + per-iteration hops).
- Fallback: bound the stack depth structurally (prod's 1024 cap) if the
  unbounded chain fights.

## 2. evmj flag-only entries (~½ day)

Extend `EntryK` with the metadata entries (AccountWarmed/Touched/
Created flags, NonceBump's `saturating_sub`) — each has a trivial undo;
the value-state theorems are untouched, the alphabet residue of A8\*
closes. Mostly contract work; the spurious-dragon PRECOMPILE3 special
case in AccountTouched's revert needs a ledger note (state-dependent
skip).

## 3. Disjointness review (A8\* final residue, review not proof)

One sitting with master: the michelson durable subtree (`/tez/…`),
revm's `EvmState`, and the layered side queues never alias. Each write
site listed with its path/keyspace; lands as a § 7 row update with
file:line, NOT a spike.

## 4. Self-transfer re-admission (evmj, ~1h)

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
