# Proving session — prepared targets (2026-06-11)

Queued work for the next `cargo creusot` session, cheapest-first. Each item
has the exact statement to attack; spec anchors refer to
`tezos-x/docs/nac-creusot-spec.md` (dashboard = current truth). Rules:
no admits, no `#[trusted]`; record every forced invariant in
SPIKE-FINDINGS + the dashboard + the § 6 Log in the same session.

## 1. NAC-IDENT same-runtime round-trip (alias spike) — ~30 min

Composition of the proven `theorem_roundtrip` (G6a) with the sender
injection. In `nac-creusot-alias-spike`:

```rust
// sender(hop_{r'→r}(hop_{r→r'}(a))) = a — never the double derivation.
// Hypothesis: ensure-before-resolve discipline (I-11): the first hop's
// alias is recorded before the return hop resolves.
#[requires(/* a native in r; registry healthy (G5 precondition) */)]
#[requires(/* C records alias(a, r') = Alias(a)  — I-11 */)]
#[ensures(result == a /* the recorded native, exactly */)]
pub fn theorem_ident_roundtrip(/* model types as in theorem_roundtrip */) -> Native;
```

Expected: a few lines on the existing structural model. On green: spec
NAC-IDENT pending (b) → folded into Proved 📐 scope; update badge + Log.

## 2. NAC-RCPT-VAL dust corollary (amount spike) — ~30 min

Class (ii) of the divergence bound, as a corollary of the proven floor
chain (`lemma_trunc_is_div` → `theorem_no_mint_to_mutez_exact`):

```rust
// value_logged − durable_delta = w mod 10¹², hence 0 ≤ div < 10¹².
#[requires(w@ / pow10(12) <= u64::MAX@)]
#[ensures(/* w@ - parse_to_mutez(format_from_wei(w)).unwrap()@ * pow10(12)
            == w@ % pow10(12) */)]
pub fn theorem_rcptval_dust_bound(w: u128) -> ();
```

On green: the (ii) class of NAC-RCPT-VAL moves from battle-test-reported to
machine-checked; classes (i)/(iii)/(iv) still need their one master read
each (see spec § 6 Log 2026-06-11).

## 3. NAC-EVT merge invariant (new small spike or journal-spike ext) — ~½ day

Recopy `merge_crac_internals` (+ `drain_reentrant_crac_ops`) over the
INV-J2 receipt model extended with per-receipt events:

```text
THEOREM evt_merge_unique:
  (∀ r ∈ receipts. count_crac_events(r) ≥ 1 ∧ same_crac_id(receipts))
  ⟹ count_crac_events(merge(receipts)) = 1
```

Also re-pin the `apply.rs:283-299` ordering citation from `968266fcd8` to
current master (flagged in the spec).

## 4. M3 go/no-go probe: S0–S2 of the atom spike — ~2–5 days, research-grade

Per the M3 design note (spec § 6 Log 2026-06-11):
- S0: scaffold `nac-creusot-atom-spike` — recopy journal-spike types,
  `World`, `EvmOp`/`MichOp`, fuel-recursive `serve_evm`/`serve_mich`,
  prove `inv_w` preservation only.
- S1: reference `EvmJournalModel`; prove EJ-1..EJ-3 (EJ-6 imported from
  the withdrawal spike).
- S2: **ATOM-1(a)+(b)** — carry `frame_capital` (I-1) through the serve
  recursion; `theorem_atom1_catch_restores`.
- Known risk: rich invariants × mutual recursion × `&mut World`. Fallbacks:
  split borrows (slot-spike narrowing pattern) or drop to Why3 directly.
- Stop rule: if S2 is not green after the fallback, report no-go before
  committing the M3 calendar.

## Toolchain reminders

- `cargo creusot` per spike; success prints `Proved (N) ✔` with no `✘`.
- creusot-std redirected via `[patch.crates-io]` in `~/.cargo/config.toml`;
  provers via why3find (`why3find.json` per spike).
- Solver lessons: index-natural quantifiers, one-hop `proof_assert!`
  chains, bool-form lemma wrappers, `len ≤ old_len` for subsequence axioms,
  Box cons-lists for recursion. Full list: README § Creusot-build notes.

## After the session (dashboard-first)

For every green theorem: update the spike's SPIKE-FINDINGS.md, the spec's
status table + property body, rebuild `nac-creusot-spec.html`, add a dated
§ 6 Log entry, refresh the in-tree HTML copy here, commit both repos.
