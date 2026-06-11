# nac-creusot-alias-spike — findings

**Status: Proved (12 files) ✔ — no admits, no `#[trusted]`.**

The alias system, specified and proven **generically over N runtimes**
(runtime ids are arbitrary `usize` — nothing in the model or the theorems
fixes their number). Sources: the `Registry` trait and dispatcher
(`kernel/src/registry_impl.rs`), `resolve_routing`
(`tezosx-types/src/lib.rs:196-224`), the per-runtime `ensure_alias`
branch structure (`tezosx-tezos-runtime/src/lib.rs:959-1100`), and the
Linear RFCs *Cross-runtime contract calls in Tezos X* (§ Accounts) and
*Generalised alias code*.

## What is proven

- **`lookup` / `ensure_alias` / `translate`** fully characterized:
  branch 1 (recorded alias → return, zero writes), the **capture guard**
  (recorded `Native` → refuse, registry untouched), branch 2/3
  (record + materialize); `translate` = `resolve_routing` + derivation,
  including the `Transitive` arm prod marks *"unreachable in two runtime
  mode"*.
- **G2 read/write agreement** (`theorem_compute_equals_ensure`, H-0056
  generalized): the materialized address ≡ the pure derivation, for any
  runtime pair.
- **G3 idempotence** (`theorem_ensure_idempotent`): the second ensure
  returns the same address and leaves the registry bit-for-bit unchanged.
- **G6a round-trip** (`theorem_roundtrip`): translating an ensured alias
  back to its basis runtime returns exactly the recorded native — no
  re-derivation drift.
- **G6b transitive collapse — the N ≥ 3 theorem**
  (`theorem_transitive_collapse`):
  `translate(translate(n, r2), r3) == translate(n, r3)` — routing an
  alias toward a third runtime re-derives from the recorded basis. The
  code path that makes Tezos X's alias design already-correct for a
  third runtime is now proven, before any third runtime exists.
- **G6c chain canonicalization** (`theorem_chain_canonical`,
  fuel-recursive over a hop cons-list): through ANY sequence of hops
  (ensuring at each, the prod discipline), the running address is at
  every step **at most one derivation away from the original native** —
  aliases never stack.
- **G4 injectivity** (`lemma_alias_injective`): same-runtime aliases of
  distinct natives are distinct (A2 structural), across all source
  runtimes (repr-disjointness baked in).

## Spec discoveries

1. **Registry completeness is a correctness precondition, not metadata
   (invariant I-11).** `translate`'s `requires` demands the source be
   native or a *recorded* alias: prod's `Native` fallback on an
   unrecorded alias would re-derive **from the alias's own repr** —
   a double derivation that breaks round-trip and chain collapse. Prod
   maintains the discipline by ensuring before resolving
   (`revm/src/journal.rs:673-777`); the model makes it a machine-checked
   precondition. (The model's types make alias-of-alias unrepresentable —
   delta PA2 — which is the design goal stated as a type.)
2. **The "healthy registry" predicate**: no derived address recorded
   `Native`. It is exactly what A2 (collision resistance) maintains and
   what the ensure-time capture guard refuses to corrupt
   (`lib.rs:1017-1021`); the chain theorem needs it as a precondition —
   surfacing that a single capture (H-0053's 160-bit collision, or a
   back-stop misfire) poisons not just one alias but the *liveness* of
   every chain through it.

## Fidelity ledger (model → prod deltas)

| # | Delta | Risk |
|---|-------|------|
| PA1 | addresses are structural pairs (`(rt,id)` native, `(rt,basis)` derived); prod digests (blake2b_160 / keccak[..20]) and string formats (b58check / hex) are not modeled | A2 + repr-disjointness made structural; the real digests' collision resistance is the standing A2 idealization |
| PA2 | alias-of-alias is unrepresentable **by type**; prod prevents double derivation by routing discipline only | the model encodes the design goal; the prod-side gap is exactly invariant I-11 |
| PA3 | back-stop evidence (EVM `nonce > 0` / code-presence promoting Unknown→Native at read time, with gas — `registry_impl.rs` tests) out of scope | affects `read_origin` of *native* addresses, not the alias records |
| PA4 | forwarder materialization (branch 3: code deploy + storage encode + gas metering) collapsed into the record write | forwarder behavior (tez redirection, runtime-agnostic code) is the *Generalised alias code* RFC's scope — G7, pending |
| PA5 | the record store is an association `Vec` with linear lookup; prod stores per-account `/origin` durable records | same map semantics under INV-REG key uniqueness |

## Notes

- `dead` (the creusot-std builtin body marker) is not available to user
  logic functions — state equalities by constructing enum values directly
  in Pearlite (`MAddr::Derived { rt: target, … }`), which the translator
  handles fine, including under quantifiers.
- By-value params need no deref in contracts even when match-bound
  references are in scope (`rt: target` vs `basis_rt: *rt`).

## 2026-06-11 — NAC-IDENT round-trip (session target 1)

`theorem_ident_roundtrip` (Proved, 13 ✔ total): a native caller in `rt`
crossing to `r2` whose alias calls back home speaks as the **recorded
native exactly** — never `d_rt(repr(d_r2(repr(a))))`. Hop 1 asserts
NAC-IDENT-1 in-model (the injected sender is the ensured alias, never the
raw caller); hop 2 is the `RoundTrip` arm. Hypotheses: `inv_reg` +
ensure-before-resolve (I-11) + `rt ≠ r2`. First-shot green.
