# Phase 6.6 — Symbolic Reward Modelling Plan

Status: drafting (session 33g, 2026-04-25).

User decision (session 33g): "Adaptive issuance is in the scope,
normally the baking rights is too, I think it should be b" — i.e.
symbolic modelling rather than proto-as-oracle passive sync.

## Goal

Close the baker_1 / baker_2 reward-drift gap revealed by the
Phase 6.4 / 6.5 reproducer
([test_staking_phase64_reward_observation.ml]):

```
ValidationMachine: baker_2 stk_self_stake mismatch
  — model=200002466189  proto=200002470042
```

…by adding spec-side reward semantics that match proto's behaviour
under non-zero issuance, including adaptive issuance rate and
baking-rights stake-weighted leader selection.

This is genuinely new specification work — extending
`ConsensusStakingSpec.v` (and possibly a sibling file) with
formulas that are currently abstracted away as parameters.  It is
expected to span several sessions.

## Scope

In scope for Phase 6.6:

1. **Per-block reward formula** — given proto reward parameters
   and a single baker, what tez amount is added to that baker's
   pool per baked block?  Includes `baking_reward_fixed_portion`,
   `baking_reward_bonus_per_slot`, `attesting_reward_per_slot`.
2. **Adaptive issuance rate** — the fixed-point computation that
   scales reward magnitudes by the network-wide staked-ratio
   (`total_frozen / total_supply`).  Proto computes this each
   cycle in `Adaptive_issuance_storage`.
3. **Baking rights** — leader selection is stake-weighted across
   all bakers.  Need a model of "given a network state, what is
   the probability that baker B wins round 0 of a given level?"
4. **Harness integration** — automatically inject
   `do_reward_net baker rho` for each block at the level the
   harness drives proto.  Either:
   - (i) deterministic: harness queries proto at each step for
     "which baker just baked", then injects the corresponding
     reward in the model; OR
   - (ii) symbolic: harness pre-determines the baker schedule
     using the spec's leader-selection formula and asserts proto
     follows.
   (i) is closer to the existing harness style; (ii) is what
   "verification of baking rights" really means.

Out of scope for now (deferred to a hypothetical Phase 6.7+):
- Slashing of attestation rewards (we don't currently model slot
  attestations as a separate game).
- Reward-vesting timing (proto delays reward credit by some
  cycles; we'll likely abstract this out by treating rewards as
  immediately-credited at cycle end in the spec).
- DAL rewards (out of staking-spec scope).

## Sub-phases

Each sub-phase is intended to be one session (1-3 hours) and
land cleanly with all prior tests still GREEN.

### 6.6.1 — Per-block reward formula in the spec

Add to `theories/ConsensusStakingSpec.v`:

```
Definition per_block_reward (issuance_per_block : Z) (baker_stake : Z)
                            (network_total_stake : Z) : Z := ...
```

Where `issuance_per_block` is the proto parameter scaled to
per-block resolution, and the formula is proto's:
- baker.spendable += baking_reward_fixed_portion
- baker.frozen += baking_bonus * (slots_for_baker / committee_size)
- bakers.frozen += attesting_reward * (attesting_slots / committee_size)

(Rough.  Need to read proto's exact formulas in
`Delegate_rewards.ml` and translate to spec.)

**Acceptance**: Rocq compiles with new lemma; no Admitted; no
existing test changes.

### 6.6.2 — Reward step injected in the harness

Add a `RewardBlock of int` step (baker_idx of the proposer) and
have `ConcreteMachine.apply_step` (or `ValidationMachine.apply_step`)
automatically prepend a `RewardBlock <proposer>` step before each
block bake.  In `SymbolicMachine.apply_step`, `RewardBlock b`
applies `do_reward_net (nth_baker_addr b) rho n` where `rho` is
read from the proto reward parameters via `per_block_reward`.

**Acceptance**: phase64 reproducer flips from RED-when-divergence
to GREEN (as in Test Successful, divergence resolved).  Existing
regressions still GREEN.

### 6.6.3 — Adaptive issuance fixed-point in the spec

Add to a new file `theories/AdaptiveIssuance.v`:

```
Definition staked_ratio (n : network_state) (total_supply : Z) : Q := ...
Definition issuance_rate_per_cycle (sr : Q) : Q := ...  (* proto's curve *)
```

Track `total_supply` in the network state.  At each cycle end,
compute `issuance_rate` as a function of `staked_ratio`.

**Acceptance**: spec-side AI rate matches proto's
`Adaptive_issuance_storage.dynamic_part` for a chosen sample of
states.  Conformance test calling proto's AI function and the
spec's, comparing.

### 6.6.4 — Baking rights specification + verification

Add to a new file `theories/BakingRights.v`:

```
Definition baking_rights (n : network_state) (level : Z) (round : Z)
                         : address := ...
```

Encodes proto's stake-weighted leader-selection sampler.
Probabilistic (samples from a hash) — model as a deterministic
function over `(level, round, network_state, randomness_seed)`.

**Acceptance**: spec's `baking_rights` agrees with proto's
`Delegate_sampler` on a sample of `(level, round)` queries.

### 6.6.5 — Cross-pool reward distribution

When baker B earns a block reward, the model's `do_reward` splits
it among baker.spendable, baker.frozen, baker_edge, and stakers.
Verify this split matches proto for non-primary bakers (no
external stakers — all of rho goes to baker.frozen) AND for
baker_0 (with the staker — verify the share-proportional split).

**Acceptance**: extended phase64 reproducer with the staker
position large enough to surface divergent split rounding GREEN.

## Risk notes

- **Adaptive issuance fixed-point is non-trivial.** Proto uses a
  parametric reward curve (`reward_coefficient_for_storage`).
  Translating to Rocq may require Q (rational) arithmetic, which
  current spec doesn't use much.  May need to introduce a Q-typed
  field.
- **Baking rights are probabilistic.** The deterministic
  abstraction (sampler-as-function) is the standard way to model
  this; proof of "spec sampler agrees with proto sampler" requires
  matching the hash-and-cumulative-stake formula exactly.
- **Multi-session commitment.** Each sub-phase ~1-3 hours; total
  ~6-12 hours of work spread over several sessions.  User should
  check in regularly to redirect if priorities shift.

## Today's session goal (33g)

Land **this plan** (you're reading it) so future sessions have a
roadmap.  Begin Phase 6.6.1 (per-block reward formula) only if
session budget allows.
