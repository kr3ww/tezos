# Creusot spike — cross-runtime crossing: FAITHFUL wei↔mutez model

**Date:** 2026-06-14 (audit-corrected)
**Verdict:** `Proved (4 files) ✔` — no `#[trusted]`.

## Audit correction

The first version modelled the EVM→Michelson crossing as `mich += amt − dust`
with `dust` *conserved* into a `burned` sink. A fidelity audit found that
**invented**: production debits the **full wei** amount, credits
`floor(wei / 10¹²)` **mutez**, and **destroys** the sub-mutez residue (zeroes the
gateway precompile balance — `burn_gateway_residual` → `set_balance(U256::ZERO)`,
`revm/src/precompiles/runtime_gateway.rs:550`). There is no dust sink, and the two
runtimes use **different units** (EVM `U256` wei vs Michelson `u64` mutez, ratio
`10¹²`) — exactly where the loss arises (`parse_tez_to_mutez` truncates,
`tezosx-types/src/headers.rs:165`). This rewrite is faithful to that mechanism.

## What is proved (dual units: EVM wei `u128`, Michelson mutez `u64`)

- **`crac_to_mich` (EVM→Michelson, lossy):** `Applied` ⟹ EVM source `− amt` (full
  wei), Michelson dest `+ floor(amt / 10¹²)` mutez, all other cells unchanged;
  `Reverted` ⟹ both ledgers unchanged. Plus a **result-iff-guard** ensures.
- **`crac_to_mich_residue_bound`:** the destroyed value is exactly
  `amt − floor(amt/10¹²)·10¹²` = `amt mod 10¹²`, and `0 ≤ it < 10¹²` (sub-mutez).
  **Value is NOT conserved** across the lossy crossing — this quantifies the
  bounded loss.
- **`crac_to_evm` (Michelson→EVM, lossless):** `Applied` ⟹ Michelson source
  `− amt` mutez, EVM dest `+ amt·10¹²` wei (exact — the up-conversion multiplies,
  no dust). Plus a result-iff-guard ensures.
- **`round_trip` (chain abstraction, faithful):** EVM `acc` → Michelson `m` → EVM
  `acc` nets a loss on `acc` of **exactly the first leg's truncation residue**
  (`amt mod 10¹²` wei); `m` is restored. Value is **not conserved** (the residue
  was destroyed going down) — the honest cross-runtime round-trip cost.

## Verify

```
cd contrib/nac-fv/nac-creusot-success-mich-spike
eval $(opam env --switch=/home/saroupille/.local/share/creusot --set-switch)
export PATH=$PATH:$HOME/.cargo/bin:$HOME/.local/share/creusot/bin
timeout 1200 cargo creusot 2>&1 | tail -6
# → Proved (4 files) ✔
```

## Fidelity note

`u128` wei covers the reachable wei supply (cf. the H2 wei-range conservation
spike); `u64` mutez covers the tez supply. The `10¹²` ratio and the
floor-truncate-then-destroy semantics are now modelled explicitly — the loss the
real gateway realizes is faithfully a destroyed sub-mutez residue, not a conserved
quantity.
