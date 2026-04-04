# op_compare — Development Journal

## 2026-04-04 — All phases complete

### What was built

**Rocq theories** (6 files, ~700 loc):

| File | Lines | Theorems | Admitted |
|------|-------|----------|---------|
| `OpCmpTypes.v` | ~147 | — (definitions only) | 0 |
| `OpCmpFunction.v` | ~160 | — (definitions only) | 0 |
| `OpCmpTotalOrder.v` | ~550 | 28 | 0 |
| `OpCmpSemantics.v` | ~208 | 24 | 0 |
| `OpCmpConsistency.v` | ~148 | 17 examples | 0 |
| `OpCmpExtraction.v` | ~53 | — | 0 |

**OCaml + dune** (5 hand-written files + 2 dune files):
- `Datatypes.ml`, `BinInt.ml`, `OpCmpTypes.ml` — shims (~80 loc total)
- `test/test_op_cmp.ml` — 8 QCheck properties (~220 loc)
- `extraction/dune`, `test/dune`

**All 8 PBT tests pass** on first run.

### Non-obvious design decisions

**Manager transitivity requires three gas preconditions, not one.**
Initial attempt used only `manager_gas_pos w2 → ...`.  Counterexample:
`g2=1, f2=0, g1=-1, g3=-1` makes `f1*g3 < f3*g1` false even though
the hypotheses hold.  Fixed by requiring `wf_operation_weight` for all
three operands.

**Cross-multiplication proof strategy.**
The key algebraic chain is:
```
f1*g3*g2 = f1*g2*g3 < f2*g1*g3 = g1*(f2*g3) < g1*(f3*g2) = f3*g1*g2
```
This is threaded with `Z.mul_lt_mono_pos_r/l` (which requires `0 < p`,
not `p > 0`) and closed with `lia`.  `ring_simplify` alone was unreliable
because it produces different canonical forms for the same polynomial;
`replace ... by ring` was used instead.

**`..` tactic syntax invalid in Rocq 9.**
`[ t1 | t2 .. | t3 ]` is a parse error mid-list.  The transitivity
proof for `compare_operation_weight` was restructured using `try` tactics
instead.

**Extraction generates `open BinInt` despite `Extract Constant Z.*` directives.**
The `Extract Constant Z.compare => "Stdlib.compare"` directive did not
eliminate the `BinInt` module reference in the extraction output.  Three
shim modules are provided as the reliable workaround (matching the
two-library dune pattern from the `token` formal project).

**`linarith` not available in this project's Rocq setup.**
Only `lia` (from `Stdlib.Lia`) is imported.  All arithmetic goals use `lia`.

### Metrics

- Rocq compilation: `opam exec --switch rocq -- make` → clean
- `Print Assumptions`: no axioms beyond `Stdlib` defaults
- PBT: `dune exec test/test_op_cmp.exe` → `success (ran 8 tests)`

## 2026-04-04 — Conformance test + semantic completeness pass

### What was added

**Conformance test** (`conformance_test/`, 2 files):
- `test_op_cmp_model_conformance.ml` — 10 Alcotest tests comparing
  `Operation.compare` (protocol, `int`) vs
  `OpCmpFunction.compare_operation_weight` (model, `comparison`) by sign
- `conformance_test/dune` — links `tezos-protocol-alpha.protocol`,
  `op_cmp_model`, `op_cmp_shims`, `alcotest`, `bls12-381.archive`,
  `octez-rust-deps`

**Six additional semantic theorems** in `OpCmpSemantics.v`:
- Cross-pass: `voting_gt_noop`, `anonymous_gt_noop`
  (completing all C(5,2)=10 cross-pass pairs)
- Within-consensus: `aggregate_gt_preattestation_same_round`,
  `attestation_higher_level_wins`
- Within-anonymous: `dal_entrapment_gt_vdf`, `vdf_gt_seed_nonce`
  (completing all 6 adjacent anonymous-tier pairs)

Total semantic theorems: 12 → 18.

### Non-obvious decisions

**`(type k) (c : k contents)` annotation is mandatory.**
Without the explicit kind parameter, OCaml resolves
`{contents = Single c; signature = None}` against the last
`packed_protocol_data`-fielded record in scope and reports a type error
("This expression should not be a record, the expected type is
`operation_data`").  The local type variable `(type k)` forces OCaml to
treat the record as `k protocol_data`.

**`bls12-381.archive` + `octez-rust-deps` in dune.**
`tezos-protocol-alpha.protocol` links BLS12-381 C stubs.  Without these
two extra dune dependencies the linker fails with `_blst_*` undefined
symbols.  The `(:include %{workspace_root}/macos-link-flags.sexp)` link
flag is also required on macOS.

**TC6 and TC10 are model-only.**
Double-consensus/double-baking evidence requires constructing heavyweight
SNARK proofs for a live protocol context.  The conformance test verifies
the anonymous-tier ordering on the model side only and notes this
explicitly.  Aggregate attestations similarly require a full committee
with valid slot indices.

**Missing theorems discovered post-code.**
A completeness audit of `OpCmpSemantics.v` against the comparison
function found 6 theorems absent from the initial pass: 2 cross-pass
(noop is ranked 0, below everything), 2 within-consensus (aggregate vs
preattestation; higher level wins), 2 within-anonymous (DAL entrapment
and VDF tiers).  All 6 were added and compile with zero `Admitted`.

### Metrics

See consolidated benchmark metrics at the bottom of this journal.

---

## Benchmark Metrics

| Metric | Value |
|--------|-------|
| Interaction count (user↔assistant turns) | _fill in_ |
| Correction count (user redirected approach) | _fill in_ |
| Rework episodes (phases restarted) | _fill in_ |
| Token cost (session delta from `/cost`) | _fill in_ |
| Theory files | 6 |
| Lines of Rocq (`wc -l theories/*.v`) | 1506 |
| Lines of OCaml — extracted (auto-generated) | 181 (OpCmpFunction.ml + .mli) |
| Lines of OCaml — hand-written shims | 126 (Datatypes.ml + BinInt.ml + OpCmpTypes.ml) |
| Lines of OCaml — QCheck PBT | 225 (test_op_cmp.ml) |
| Lines of OCaml — conformance test | 364 (test_op_cmp_model_conformance.ml) |
| Top-level theorems (Semantics) | 24 |
| Top-level theorems (TotalOrder) | 5 |
| Supporting lemmas (TotalOrder) | 35 |
| Ground-term examples (Rocq) | 14 |
| PBT tests (QCheck) | 8 |
| Total PBT cases | ~800 |
| Conformance tests (Alcotest) | 10 |
| Admitted | 0 |
| Extra axioms | 0 |
| Extraction attempts | 2 (`Extract Constant Z.*` directives insufficient → shim approach) |
| dune library split iterations | 2 (single library → op_cmp_shims + op_cmp_model) |
| Key proof obstacles | 2 (manager transitivity requires 3-gas preconditions; cross-multiplication canonical form) |
