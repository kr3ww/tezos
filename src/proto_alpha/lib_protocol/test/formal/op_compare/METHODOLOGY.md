# op_compare Formal Specification — Methodology

## Goal

Provide machine-checked assurance that `compare_operation_weight` in
`operation_repr.ml` implements a strict total order and respects the
intended pass hierarchy (Consensus > Voting > Anonymous > Manager > Noop).

## Approach

### 1. Type abstraction

The protocol uses a GADT `'pass weight` indexed by pass.  We flatten this
to a single OCaml-style inductive `weight` in Rocq.  Fields that are
compared byte-by-byte (public-key hashes, block hashes, vdf result bytes)
are all modelled as `list Z` to avoid importing crypto primitives.  Fields
that are compared numerically (level, round, slot, fee, gas) are `Z`.

This abstraction is conservative: it preserves the comparison ordering while
hiding irrelevant structure.

### 2. Function transcription

`OpCmpFunction.v` is a line-by-line Rocq transcription of the OCaml
comparison functions.  The correspondence is checked informally by
side-by-side reading; a future co-derivation or diff-test could
strengthen this link.

### 3. Total-order proof (`OpCmpTotalOrder.v`)

We prove `compare_operation_weight` satisfies:

- **Irreflexivity** (via `Eq` case of the comparator)
- **Asymmetry**: `compare a b = Lt → compare b a = Gt`
- **Transitivity**: `compare a b = Lt → compare b c = Lt → compare a c = Lt`

The proof is stratified: each pass-level comparator is shown to be a
total order first, then the cross-pass dispatcher is handled by case
analysis on the pass pair.

Manager transitivity requires all three gas values to be positive
(cross-multiplication invariant).  This is discharged by the
`wf_operation_weight` predicate, which encodes the protocol invariant
`gas > 0` for all well-formed manager weights.

### 4. Semantic theorems (`OpCmpSemantics.v`)

Each cross-pass inequality is stated as a theorem and proved by
`reflexivity` (the Rocq kernel evaluates the comparator on symbolic
pass tags).  Within-pass theorems (higher round wins, higher ratio wins,
etc.) use `lia` and `Z.compare_*` lemmas.

### 5. Ground-term regression tests (`OpCmpConsistency.v`)

Concrete `Example` propositions exercise specific numeric inputs.  All
proofs are by `reflexivity`, meaning the Rocq kernel evaluates the
extracted function to `Eq`, `Lt`, or `Gt` at type-checking time.  Any
regression in the comparison logic will break these examples.

### 6. Extraction and shims

Rocq's `Extraction Library OpCmpFunction` generates `OpCmpFunction.ml`
which opens `BinInt`, `Datatypes`, and `OpCmpTypes`.  These modules do
not exist outside the Rocq opam switch, so three hand-written shim
modules are provided:

- `Datatypes.ml` — `type comparison = Eq | Lt | Gt`
- `BinInt.ml` — `module Z` with `compare` and `mul`
- `OpCmpTypes.ml` — OCaml equivalents of the Rocq types

The two-library dune layout (`op_cmp_shims` + `op_cmp_model`) ensures
the shim types are in scope when the extracted `.mli` is compiled.

### 7. Property-based testing

QCheck tests (`test/test_op_cmp.ml`) exercise the extracted OCaml code
on randomly generated `operation_weight` values.  Properties tested:

- Total-order laws (reflexivity, asymmetry, transitivity)
- Cross-pass dominance (Consensus > Voting > Anonymous > Manager > Noop)
- Manager fee/gas ratio ordering (cross-multiplication form)

### 8. Conformance testing (`conformance_test/`)

`test_op_cmp_model_conformance.ml` closes the gap between the extracted
model and the production protocol by running **both** comparison functions
on the same inputs:

- `Operation.compare` — the protocol's exported comparator (returns `int`)
- `OpCmpFunction.compare_operation_weight` — the extracted model (returns
  `Datatypes.comparison`)

Agreement is checked on sign: `sign(proto) = cmp_to_sign(model)`.

Operations are constructed without a live block context by using
`pack_contents` to wrap typed operation contents with explicit kind
annotations.  The key OCaml subtlety: `{contents = Single c; signature = None}`
must be annotated as `k protocol_data` (not the variant `packed_protocol_data`)
to prevent OCaml from resolving the record syntax against the wrong type.

Ten test cases cover all assurance-chain claims:
- TC1–TC2: cross-pass ordering (consensus > manager, voting > anonymous)
- TC3–TC5, TC10: within-consensus (tier, round, slot, aggregate)
- TC6: within-anonymous (double_consensus > double_baking — model only)
- TC7, TC9: within-manager (ratio, equal-ratio)
- TC8: reflexivity

The conformance test requires `bls12-381.archive` and `octez-rust-deps`
in its dune stanza because `tezos-protocol-alpha.protocol` transitively
pulls in BLS12-381 C stubs.

## Known gaps

- The model is a manual transcription of `operation_repr.ml`.  If the
  OCaml source changes, `OpCmpFunction.v` must be updated by hand.
- The `wf_operation_weight` precondition on transitivity is needed only
  for manager weights; all other passes are unconditionally total.
