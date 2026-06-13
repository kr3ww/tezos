# nac-creusot-iface-spike — findings

**Status: 1 obligation proved (`seam_persist`) ✔; the interface fn is
`#[trusted]`. This crate PROVES nothing about Michelson — it is the
explicit, machine-expressible record of a SHARED MODELLING ASSUMPTION
(A18) at the NAC × michelson-fv seam, plus the named obligation
(MIR-EFFECT-CONFINE) that would actually discharge it.**

## Why this is a declaration, not a discharge (audit 2026-06-13)

An independent auditor checked whether A18 is dischargeable by reusing
the `francoisthire/michelson-fv` campaign. Verdict, per clause:

- **A18.1 effect confinement — POSITED on both sides (NOT discharged).**
  Every michelson-fv `interp ≡ denote` theorem constrains the STACK
  (`Seq<Value> -> Seq<Value>`): `step-spike/src/lib.rs:158`,
  `unified-spike:122/:379`, MIR-OP-1 `integrated-spike:379-383`. No green
  theorem outputs `(storage', ops)`. The `(param,storage)->(ops,storage)`
  shape lives in a PROSE COMMENT (`conservation-spike:3`), and the
  conservation theorem runs over a free-standing `Operation` queue never
  connected to interpreter output. The effect opcodes (`g8-spike:53-63`)
  prove per-opcode op-push wiring but, with `ops: &mut Vec`, DEFINE
  effects to flow through the returned vector — they posit the
  confinement A18.1 needs proved. So A18.1 is common to BOTH campaigns;
  composing them does not remove it.
- **A18.2 totality — PARTIAL.** MIR-E2E-TYPE (`typesound-spike:185-189`,
  progress+preservation) + MIR-OP-1 `Err⇒false` give real "no
  type-wedge", but per-opcode, model-only, over the stack — not
  whole-interpreter, not over the seam. PENDING-DEPENDENT on
  MIR-E2E-WIRE + MIR-UNIFY for the seam-level statement.
- **A18.3 no failure footprint — rides on A18.1.** Trivial given
  confinement; a posit without it.

## Consequence

The only honest composition claim today: **NAC and michelson-fv SHARE
the effect-confinement posit; the seam is a named shared axiom (A18),
not a discharged edge.** Recorded as assumption A18 in the spec § 7,
with MIR-EFFECT-CONFINE as the future obligation that would turn it into
a real discharge (itself gated on MIR-UNIFY + MIR-E2E-WIRE upstream).

This is a NEGATIVE result, and it is the valuable one: it stops a false
"the two campaigns compose" claim and pinpoints the exact missing
theorem.
