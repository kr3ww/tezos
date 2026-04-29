# Per-algorithm view-gas cap — design and trade-offs

## What this note is

The authenticator-contract hook pre-charges a fixed amount of gas at
validate to bound the on-chain view that runs `CHECK_SIGNATURE`. The
PoC originally used a single uniform cap (`global_gas_cap_cost = 5_000`
gas) tuned for Ed25519. Pre-existing tests with non-Ed25519 sources
(e.g. `test_inbox_max_number_of_messages_per_level` with a tz2/tz3
bootstrap account) tripped the cap because Secp256k1 / P256 / BLS
`CHECK_SIGNATURE` is more expensive than Ed25519 — and so is the
parse-time bytes-handling for large unsigned operations.

This note records the design that replaced it: a per-algorithm cap
selected at validate time from the operation's signature shape,
falling back to a worst-case cap for the multi-key (`For_auth`) flow.

## The design

`Authenticator_contract.gas_cap_kind_for_op op` picks the cap based
solely on what's available on the wire:

| Op shape                                        | Cap kind         | Rationale                                                                                       |
|-------------------------------------------------|------------------|-------------------------------------------------------------------------------------------------|
| Head content is `Old_reveal { public_key; _ }`  | algo of that pk  | The pk is in the op; trust it directly.                                                         |
| No reveal in batch + signature `Signature_alone`| algo of source pkh | Default-key path: `Authenticator.apply_reveal` seeded `default := source pk`, algos line up. |
| Anything else (`For_auth _`, `Tzx_reveal _`, mismatch) | `Multi_key_cap`  | Resolving the precise key would require validate to crack the envelope and look up a name in the authenticator's storage — see "the trade-off" below. |

Caps (atomic-step gas, see `gas_cap_milligas_of_kind` in `authenticator_contract.ml`):

| Cap kind           | Gas    | Notes                                                                |
|--------------------|-------:|----------------------------------------------------------------------|
| `Ed25519_cap`      | 12_000 | Sized for worst-case op size; ~0.16 mutez over a typical 1.6 K bench measurement. |
| `Secp256k1_cap`    | 12_000 | Secp256k1 `CHECK_SIGNATURE` is actually cheaper than Ed25519.        |
| `P256_cap`         | 12_000 | Empirical: 9_740 gas measured on the cold-cache + max-message-list scenario; +20% headroom. |
| `Mldsa44_cap`      | 12_000 | Same cost model as Ed25519.                                          |
| `Bls_cap`          | 14_000 | BLS `CHECK_SIGNATURE` adds ~1.5 K base + 3×size scaling.             |
| `Multi_key_cap`    | 14_000 | Same as `Bls_cap`: any algo could be the named key.                  |

Validate consumes `gas_cap_cost_for_op op` from the op's `gas_limit`;
`check_via_view` sandboxes the interpreter at `gas_cap_of_kind
(gas_cap_kind_for_op op)`. Both call sites use the same dispatch
function, so the pre-charge and the runtime limit are guaranteed to
agree.

## The trade-off

The `For_auth _` case is the pragmatic compromise. A user signing
with the `For_auth "name.<sig>"` envelope is using a **multi-key
authenticator** — a list registered in the KT1's storage. To pick the
exact algo's cap, validate would have to:

1. Decode the `For_auth` string to extract `name`.
2. Read the source's authenticator KT1 from
   `Storage.Contract.Authenticator_contract`.
3. Parse the KT1's `Ex_script` and locate the keys list inside its
   storage (which `iview` already does, internally).
4. `List.assoc name keys` to recover the public key.
5. Map that pk to the cap kind.

That is **almost the entire view's job**, done once at validate to
pick the cap and once again inside the view to actually verify the
signature. The PoC chose **not** to do that double lookup, and
instead pays a worst-case (`Multi_key_cap` = `Bls_cap`) cap for every
`For_auth _` op. The over-charge against the true minimum is at
worst the gap between `Ed25519_cap` and `Multi_key_cap` = 2_000 gas
≈ 0.2 mutez at 100 nanotez/gas — negligible relative to typical
operation fees, and lets validate stay oblivious to the keys list.

## Why we kept the per-algo structure anyway

Even today, the per-algo distinction is small (most caps are 12_000
gas; only BLS/Multi_key reach 14_000). The structural choice is for
the future:

- If a later iteration of the design exposes the algo at validate
  cheaply — e.g. by carrying the signing algo as a tag in the
  `For_auth` envelope, or by adding an indexer-friendly side-table —
  the cap dispatch can be tightened without rewriting the wiring.
- If a future protocol environment exposes trace inspection
  (cf. `session-notes/view-kinstr-caching-upstream.md`), the
  `Multi_key_cap` users could be split per-algo too.

In short: today the per-algo split is a small fee improvement (~0–2 K
gas savings). The bigger payoff is having the dispatch mechanism in
place so the next refinement is incremental rather than structural.

## How the caps were validated

The protocol-test integration suite (`test_validation_batch.ml`,
`test_combined_operations.ml`, `test_transfer.ml`,
`test_sc_rollup.ml`, `test_reveal.ml`) and the authenticator Tezt
suite (`tezt/tests/authenticator_contract.ml`) all pass under the
caps above. Two new bench canaries explicitly cover the `Signature_alone`
per-algo path:

- `test_bench_view_gas_per_algo_secp256k1`
- `test_bench_view_gas_per_algo_p256`

The existing `test_hook_signature_algo_canary{,_bls}` tests cover the
`For_auth` path for Secp256k1 and BLS. Ed25519 is implicitly
exercised by every other test. Mldsa44 is not yet covered by a
dedicated test (no Mldsa44 manager keys in active code paths).

## When to revisit

- A new manager-key algo is added with a more expensive
  `CHECK_SIGNATURE` than BLS.
- The reference contract's `%authenticate_manager` view body grows
  materially.
- The maximum manager-op size grows (e.g., `sc_rollup_max_messages`
  bumps), which scales the bytes-handling part of every cap.
- The protocol environment exposes trace inspection or cross-call
  algo introspection, which would let `For_auth _` resolve precisely.

If any of these happen, re-run the bench tezt and `test_sc_rollup`
max-messages scenario to recalibrate.
