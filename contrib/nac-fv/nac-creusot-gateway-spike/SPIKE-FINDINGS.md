# nac-creusot-gateway-spike — findings

**Status: Proved (11 files) ✔ — no admits, no `#[trusted]`.**

The gateway behavioral layer: three audit-backlog P1 properties specified
normatively, then proven where tractable — and, per the
"if a property isn't provable, we look" directive, the clauses that
**resist** model-level proof are flagged as findings, not buried.

## What is proven

### NAC-CLASS — error classification (the spec's own top DoS class)
- `error_status` (variant → HTTP status, `lib.rs:125-147`) and `classify`
  (status → catchable revert vs block abort, `runtime_gateway.rs:170-186`)
  fully characterized.
- **`theorem_nac_class`**: every **user-triggerable** error
  (`BadRequest`/`NotFound`/`MethodNotAllowed`/`OutOfGas` → 4xx/429)
  classifies as a catchable operation revert — never a block abort.
- **`theorem_nac_class_infra_aborts`** (counterfactual): the
  `Custom`/`HeaderError`/infra family classifies as a **block abort** —
  harmless only because it is *not* user-triggerable.

### NAC-VIEW — dispatch guards (read-only safety)
- **NAC-VIEW-1**: `proceed ∧ static ⟹ read-only selector` — no journal
  write (alias persistence, `CracSent` log, residual burn) can happen
  under STATICCALL.
- **NAC-VIEW-2**: DELEGATECALL/CALLCODE rejected for **every** selector
  (read-only included) — no identity/value re-wiring through a delegated
  frame.
- **NAC-VIEW-3**: every guard outcome is reject-before-effects or proceed.

### NAC-IDENT — sender injection (authorization-load-bearing)
- **`theorem_nac_ident_sender_is_alias`**: the sender visible to the
  callee is the **derived alias of the caller**, always an `Alias`, never
  a `Native` — so a same-runtime `tx.origin == msg.sender` EOA gate is
  bypassed (battle-test F-0015/F-0021).
- **`theorem_nac_ident_deterministic`**: the injected sender depends only
  on (caller, target) — a contract *can* safely authorize against the
  deterministic alias (the correct gate).

## What resisted model-level proof (the findings)

These are the cases the directive asks us to surface. Both are **real,
not artifacts of the model** — they mark where NAC's safety rests on a
fact a per-function proof cannot reach.

1. **NAC-CLASS is review-gated, not proof-gated (new invariant I-12).**
   The theorem is *conditional on `user_triggerable`* — and that predicate
   is a **whole-codebase reachability claim** ("no `serve` path lets user
   input reach a `Custom`/`HeaderError`/`Runtime`/… variant"), which a
   model proof cannot establish. We encoded it as a reviewed predicate so
   the table is a machine-checked gate (adding a 5xx variant and marking
   it user-triggerable fails `theorem_nac_class`), but the *faithfulness*
   of the marking to actual reachability is discharged by review at
   `968266fcd8`. The infra-aborts counterfactual makes the dependency
   explicit: NAC's top DoS guarantee is exactly as strong as that review.
   This is the mediation gap the spec audit (P1 #2) predicted, made
   concrete for one property. **Actionable**: a grep-lint over `serve`
   paths asserting no user-reachable construction of a 5xx variant — CI,
   not proof.

2. **NAC-VIEW-1's "no write under static" depends on REVM, not on the
   guard alone (assumption AV1).** The guard *rejects* a static mutating
   call — but the code comment is explicit that REVM commits a custom
   precompile's journal writes **unconditionally on `Ok` return**
   (`revm-handler::frame::Frame::make_call_frame`). So the no-write
   guarantee holds *only because* the guard returns `Err` **before** any
   write and **before** returning `Ok`. The model proves the guard's
   decision; that the decision actually precedes all journal effects in
   the real precompile body (no write between entry and the guard) is a
   recopy-structural fact, and REVM's commit-on-Ok is assumption AV1.
   A future refactor that charges or touches the journal *before* the
   STATICCALL check silently breaks NAC-VIEW-1 without failing this
   spike. **Actionable**: keep the guard as the first statements of the
   precompile (lint), and an AV1 row in the spec.

## Fidelity ledger (model → prod deltas)

| # | Delta | Risk |
|---|-------|------|
| PG1 | `error_status` models only the error rows of `build_response`; 2xx (success + `frame_result`) elided | success path is NAC-SLOT's domain (the `%collect_result` payload) |
| PG2 | `user_triggerable` is a reviewed predicate, not executable/derived | the finding I-12 above; CI-lint discharge proposed |
| PG3 | `Scheme::Delegated` models `target_address != bytecode_address`; the real `is_static` flag and CallScheme enum are abstracted | exact: the prod guard is literally these two comparisons |
| PG4 | sender injection modeled as the structural `Alias` derivation; the real `resolve_aliases` charges gas + may materialize the alias (cache miss) | gas/materialization is the alias spike's NAC-ALIAS-G* domain; identity *value* is what NAC-IDENT pins |
| AV1 | REVM commits a custom precompile's journal writes only on `Ok`, never on the `Err` reject path | REVM-structural; the load-bearing fact behind NAC-VIEW-1 |

## Notes

- Predicates used inside `#[requires]`/`#[ensures]` must be `#[logic]`,
  not executable `fn` — mirror the executable body in a `pearlite!` logic
  twin (`guard` mirrors `dispatch_guard`, `user_triggerable` is
  logic-only since reachability is a spec fact with no runtime meaning).
- Quantifying a NAC-VIEW theorem over all `Scheme`/`Selector` (a
  `#[logic]` lemma with a `forall`) is cleaner than an executable witness
  and discharges instantly on the finite enum domain.

## 2026-06-11 — fidelity-audit correction (ordering claim)

**The "STATICCALL rejected before any charge" gloss was WRONG for the
`call`(POST) arm**: at both the pin and current master (`0766a884b0`),
`charge` + 2×`charge_payload` run BEFORE the `is_static` check (pin
:724-728 vs :784; HEAD :1085 vs :1144). True for `transfer` and
`callMichelson`. No proven theorem is falsified (they state the guard
*decision*; NAC-VIEW-1's no-journal-write claim holds) — but the
"zero footprint" gloss is wrong in the GAS dimension, and the proposed
AV1 "guard-first" lint is already violated by that arm. Ledger row added;
spec NAC-VIEW reworded.

**Master drift (post-pin)**: `classify_and_charge_crac_response` gained an
`X-Tezos-Storage-Cost` branch that turns a **2xx into a block Abort**
(L2-1340 area; HEAD :221-271) — a NEW Abort producer the NAC-CLASS review
never saw. Flagged to the spec (I-12 adjudication list).
