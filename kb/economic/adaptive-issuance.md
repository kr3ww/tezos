---
title: "Adaptive Issuance"
last-updated: 2026-04-01
status: draft
---

# Adaptive Issuance

Adaptive issuance dynamically adjusts the yearly token issuance rate based on the ratio of staked tez to total supply. Higher participation leads to lower issuance, creating a self-regulating incentive mechanism.

## Core Formula

The base yearly issuance rate `f` is computed as:

```
f(x) = (1/1600) * (1/x)^2
```

Where `x` = staked_tez / total_supply (the stake ratio).

**Interpretation**: When 50% of tez is staked, issuance is ~0.25%/year. When only 10% is staked, issuance is ~6.25%/year — strongly incentivizing participation.

## Bounds

The issuance rate is bounded:

- **Static minimum**: `issuance_ratio_min` (protocol constant)
- **Static maximum**: `issuance_ratio_max` (protocol constant)
- **Dynamic maximum**: `dyn_max(x)` — decreases from 10% at x≤5% to 1% at x≥50%

The effective rate is: `max(min, min(f(x), dyn_max(x), max))`

## Reward Coefficient

The protocol stores a **reward coefficient** per cycle, not the raw issuance rate. This coefficient multiplies the base reward to get the actual reward.

```ocaml
(* adaptive_issuance_storage.ml *)
val compute_reward_coeff_ratio_without_bonus :
  stake_ratio:Q.t -> bonus:Issuance_bonus_repr.t -> ... -> Q.t
```

Components:
- **Coefficient**: Deterministic function of stake ratio
- **Bonus**: Governance-adjustable additive bonus (`Issuance_bonus_repr.t`, fixed-point)

The coefficient + bonus are computed per cycle and stored. Future cycles' issuance can be predicted (deterministic given current state).

## Issuance Modification Delay

Issuance rates are **determined in advance**:
- Current cycle's rate is already fixed
- Rates are determined `issuance_modification_delay` cycles ahead
- Past rates are immutable

This prevents manipulation: bakers cannot suddenly change issuance by altering their stake right before a cycle boundary.

## Launch and Transition

Adaptive issuance was introduced via a feature flag. The system tracks:
- `launch_cycle`: The cycle when adaptive issuance was activated
- **Transition period**: Linear interpolation between initial and final issuance bounds over a configurable number of cycles

During transition:
```
effective_bounds = initial_bounds + (cycle - launch_cycle) / transition_period * (final_bounds - initial_bounds)
```

## Key Types

```ocaml
(* issuance_bonus_repr.ml *)
type t  (* Fixed-point representation of the bonus *)
val zero : t
val encoding : t Data_encoding.t
```

Initial values:
- `initial_genesis_coeff = Q.one` (1x baseline multiplier)
- `initial_genesis_bonus = Issuance_bonus_repr.zero`

## Computation Precision

All computations use `Q.t` (arbitrary-precision rationals) internally, then convert to fixed-point for storage. This prevents precision loss in the quadratic formula.

## Key Files

- `adaptive_issuance_storage.ml` — Core computation logic
- `issuance_bonus_repr.ml` — Bonus fixed-point type
- `adaptive_issuance_costs.ml` — Gas costs for issuance computation
- `delegate_rewards.ml` — How computed coefficients translate to actual rewards

## See Also

- [Staking](staking.md) — Stake ratio that drives adaptive issuance
- [Glossary](../glossary.md) — Terms like "cycle", "delegate"
