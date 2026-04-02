---
title: "Staking & Delegation"
last-updated: 2026-04-01
status: draft
---

# Staking & Delegation

Staking is the mechanism by which delegates (bakers) lock tez as collateral to participate in consensus. Delegation allows non-baking accounts to contribute their balance to a delegate's staking power.

## Core Types

### Stake

```ocaml
(* stake_repr.ml *)
type t = {
  frozen : Tez_repr.t;              (* delegate's own frozen deposits *)
  weighted_delegated : Tez_repr.t;  (* weighted sum of delegated balances *)
}
```

**Staking weight** = `frozen + weighted_delegated` (in mutez). This determines consensus slot allocation.

### Staking Parameters

```ocaml
(* staking_parameters_repr.ml *)
type t = {
  limit_of_staking_over_baking_millionth : int32;
  edge_of_baking_over_staking_billionth : int32;
}
```

- **Staking limit**: Maximum ratio of external staking to delegate's own baking stake. Expressed in millionths (0 = no external staking, 5_000_000 = 5x leverage).
- **Edge**: Fraction of staking rewards kept by the delegate as a fee. Expressed in billionths (0 = all rewards to stakers, 1_000_000_000 = delegate keeps 100%).

### Full Staking Balance

```ocaml
(* full_staking_balance_repr.ml *)
(* Tracks the complete picture of a delegate's staking position *)
```

Components: own frozen deposits + external stakers' frozen deposits + delegated balance.

## Delegate Lifecycle

**Key file**: `delegate_storage.ml`

### Registration

A delegate is registered via a self-delegation operation. Key invariant:

> A contract is a delegate if and only if it is registered AND has a full staking balance initialized.

Once registered, a delegate **cannot be unregistered** — the state is immutable.

**Restriction**: tz5 (ML-DSA-44) addresses cannot be delegates.

### Activation/Deactivation

- Delegates start **active** upon registration
- Delegates become **inactive** after a configurable number of cycles without producing blocks or attestations
- Inactive delegates can be **reactivated** by self-delegating again

### Consensus Rights

Active delegates with sufficient stake receive:
- **Baking rights**: Ordered priority per round per level
- **Attestation slots**: Multiple slots proportional to stake

Minimum stake required: `minimal_stake` protocol constant (e.g., 6,000 tez).

## Delegation

Any account can delegate to a registered delegate:

1. Delegation does not transfer tokens — the delegator keeps ownership
2. Delegated balance contributes to the delegate's staking weight
3. Delegators share in rewards proportionally (minus the delegate's edge)
4. Delegation can be changed at any time (takes effect next cycle)

## Frozen Deposits

When a delegate bakes or attests, a portion of their balance is **frozen** as collateral:

- Frozen deposits cannot be spent while frozen
- Deposits are locked for a configurable number of cycles
- Slashing (for misbehavior) reduces frozen deposits

### Unstaking

When a delegate or staker wants to unfreeze:

1. **Request unstake**: Initiates the unfreezing process
2. **Wait period**: Deposits remain frozen for `preserved_cycles + max_slashing_period`
3. **Finalize**: After the wait period, funds become available

**Key files**: `unstake_requests_storage.ml`, `unstaked_frozen_deposits_storage.ml`

## CLST (Custom Ledger Staking Token)

CLST is a wrapped staking mechanism where stakers receive pseudo-tokens representing their share:

- Stakers deposit tez and receive CLST pseudo-tokens at the current exchange rate
- The exchange rate evolves as rewards are earned (similar to liquid staking tokens)
- Redemption converts pseudo-tokens back to tez at the current rate
- Slashing reduces the exchange rate (affects all stakers proportionally)

**Key files**: `clst_storage.ml`, `clst_finalization.ml`, `clst_redemption_requests_storage.ml`, `staking_pseudotokens_storage.ml`

## Slashing

Delegates can be **slashed** for misbehavior:

| Misbehavior | Description |
|-------------|-------------|
| Double baking | Producing two different blocks at the same level and round |
| Double attesting | Sending two different attestations for the same level and round |
| Double preattesting | Sending two different preattestations for the same level and round |

Slashing reduces the delegate's frozen deposits by a percentage determined by `Slash_percentage` module. The accuser who reports the misbehavior receives a portion of the slashed amount.

**Key files**: `misbehaviour_repr.ml`, `denunciations_repr.ml`, `delegate_slashed_deposits_storage.ml`, `slash_percentage.ml`

## Token Module

The `Token` module (`token.ml`) is the central balance management system. It handles all balance updates across different token containers:

- Implicit accounts (spendable balance)
- Frozen deposits (staking collateral)
- Unstaked frozen deposits
- Fee collection
- Block rewards

All balance changes go through `Token.transfer` which produces typed receipts (`Receipt_repr.t`) for auditing.

## See Also

- [Tenderbake](../consensus/tenderbake.md) — How stake determines consensus rights
- [Adaptive Issuance](adaptive-issuance.md) — How rewards are computed
- [Glossary](../glossary.md) — Terms like "delegate", "cycle", "frozen deposits"
