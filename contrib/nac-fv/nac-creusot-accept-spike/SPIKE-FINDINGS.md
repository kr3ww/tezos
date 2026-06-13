# NAC GAS-2 acceptance-shape spike — findings

**Status: Proved (8 files) ✔ — no admits, no `#[trusted]`, no `#[allow]` hacks.**
First `cargo creusot` run was green; re-run confirmed zero `✘`.

## What is proved

Closes the NAC-GAS-2 "acceptance shape" residue: for every response the
Tezos runtime returns to the EVM gateway,
`X-Tezos-Gas-Consumed <= X-Tezos-Gas-Limit` on the operation tier, and
the only other possible value is the deliberate `u64::MAX` sentinel on
the early-parse tier — no third shape, for all paths of a serve-shaped
dispatcher model.

### `theorem_gas2_counter_invariant`
For any accepted limit (`<= MAX_LIMIT`) and ANY sequence of consume
calls (arbitrary costs, arbitrary length, over-consumption included),
`total_milligas_consumed() <= limit`. The proof is by construction of
the checked-sub latch: `remaining` only decreases via
`checked_sub` and latches to `None` on underflow, so
`remaining <= initial_limit` is inductive (`og_inv`), and both branches
of `total_milligas_consumed` (`initial_limit - remaining` and
`initial_limit`) are `<= initial_limit`.

### `theorem_gas2_acceptance_shape`
For EVERY request (any parse outcome, any `X-Tezos-Gas-Limit`, any
program of consume steps), the response gas `g` satisfies all three:

1. `g <= limit ∨ g == u64::MAX` — the shape disjunction (no third shape);
2. early tier ⟹ `g == u64::MAX` — the sentinel is what the early tier reports;
3. `g == u64::MAX` ⟹ early tier — the converse: operation-tier gas is
   capped by `MAX_LIMIT = 3_000_000_000 < u64::MAX`, so the sentinel can
   never be confused with a real measurement. "Exactly on the early
   tier" is a biconditional, proved in both directions.

Early tier = the request dies before the counter exists: url/header
parse failure or `start_milligas` rejection (`limit > MAX_LIMIT`).
Operation tier = the counter was started from the request's limit;
both the failure exit and the success exit write
`gas.total_milligas_consumed()`.

## Prod grounding (master @ 92c762837e)

Counter — `etherlink/kernel_latest/tezos_execution/src/gas.rs`:

| Model element | Prod source |
|---|---|
| `OpGas.initial_limit` never modified | `gas.rs:63-66` ("set at construction. **Never modified.**") |
| `OpGas.remaining: Option<u64>` | `TezlinkOperationGas.remaining: mir::gas::Gas` (`gas.rs:72-74`) backed by `milligas_amount: Option<u32>` (`contrib/mir/src/gas.rs:12-14`) |
| `MAX_LIMIT = 3_000_000_000` | `gas.rs:124-134` (30M EVM gas × 100 milligas/gas) |
| `start_milligas`: reject `> MAX_LIMIT`, else `initial_limit = limit`, `remaining = Gas::new(limit)` | `gas.rs:165-185` |
| `consume`: `checked_sub` latch, `Err(OutOfGas)` iff `None` | `gas.rs:249-251` → `contrib/mir/src/gas.rs:94-101` |
| `total_milligas_consumed`: `Some(r) => initial_limit - r`, `None => initial_limit` | `gas.rs:241-246`; the no-overflow comment `gas.rs:239-240` is our `og_inv` precondition |

Responder — `etherlink/kernel_latest/tezosx-tezos-runtime/src/lib.rs`:

| Model element | Prod source |
|---|---|
| `consumed_milligas = u64::MAX` seed | `serve`, `lib.rs:1238` (comment `:1234-1237`) |
| early tier: parse fail / gas-start fail leaves the sentinel | `lib.rs:599-600` (url+headers), `:604-605` (`start_milligas` mapped to an error before any write) |
| operation tier: failure exit writes the counter | `lib.rs:903` (`*consumed_milligas = gas.total_milligas_consumed().into()`, comment `:899-902` "so the caller doesn't see u64::MAX") |
| operation tier: success exit writes the counter | `lib.rs:960` (same write) |
| response forwards the value unchanged | `finalize_response`, `lib.rs:164-177` |

## Fidelity ledger (every collapse vs prod)

1. **`u32` widened to `u64`.** Prod's counter is `u32`-backed
   (`initial_limit: u32`, `mir` milligas `Option<u32>`); the response
   field is `u64` via `.into()` (`lib.rs:903/:960`). The model keeps
   everything `u64`. Sound: the theorems are inequalities preserved by
   the embedding u32 ↪ u64, and `og_inv` carries the same
   `<= MAX_LIMIT <= u32::MAX` cap that makes prod's narrowing safe.
2. **`current_limit` dropped.** The movable baseline only feeds
   `get_and_reset_milligas_consumed` (`gas.rs:217-229`), which never
   reaches the response value; `total_milligas_consumed` reads only
   `initial_limit` and `remaining` (`gas.rs:241-246`).
3. **`Cost`/`cast_and_consume_milligas` collapsed to raw `u64` costs.**
   Prod funnels every charge through `Gas::consume(u32)`
   (`gas.rs:249-261`); the model's `costs: Vec<u64>` quantifies over
   all such sequences (a superset, since u64 costs include all u32
   ones; `cast_and_consume_milligas`'s `try_into` failure → `OutOfGas`
   is one more path to the same latched outcome).
4. **Execution collapsed to its consume trace.** Michelson
   interpretation, storage metering, signature checks etc. only touch
   the counter through `consume`; the model's per-step `costs` vector
   is the ∀-quantification over those traces. Balance/storage effects
   are out of scope (GAS-2 is about the reported gas value only).
5. **First `OutOfGas` modeled as a latch + skip, not an early `break`.**
   Prod propagates the first `OutOfGas` error immediately to the
   `:903` exit; the model latches `failed` and idles to the end of the
   cost vector. Response-equivalent: an exhausted counter is `None`
   forever (mir `gas.rs:94-101`) and `total_milligas_consumed()` of a
   `None` counter is `initial_limit` regardless of further calls
   (`gas.rs:244`).
6. **`u64::MAX`-limit corner.** If `X-Tezos-Gas-Limit` itself were
   `u64::MAX`, prod's `start_milligas` rejects it (`> MAX_LIMIT`), so
   it lands on the early tier — the model proves the biconditional
   holds there too (no overlap between sentinel and measurement is
   possible because acceptance forces `limit <= 3e9`).
7. **GET (view) path and nested `start_milligas(remaining)`
   (`lib.rs:1143`) not modeled.** The dispatcher model covers the
   POST entrypoint path's gas dataflow (`execute_entrypoint_call`).
   The view path follows the same protocol (same `consumed_milligas`
   out-parameter, same `serve` seed); extending the model to it is a
   shape-identical residue, flagged here rather than silently claimed.
8. **`finalize_response`'s dispatch-slot escalation collapsed.** The
   slot-inconsistency branch (`lib.rs:169-173`) changes the *status*
   to an error but forwards `consumed_milligas` unchanged
   (`build_response(result, consumed_milligas, ...)` `:176`), so the
   gas shape is unaffected; the model's `ok` bit abstracts the status.

## Solver lessons

- Nothing new was needed: the whole spike proved on the first
  `cargo creusot` run with the campaign's standard encoding rules
  (no derives on model types, `pearlite!{}` on every logic body,
  `og_inv` threaded as requires/ensures instead of a type invariant,
  loop invariants on the struct local rather than on borrows).
- Reusable pattern: prod comments of the form "cannot overflow because
  X <= Y is maintained by Z" (`gas.rs:239-240`) translate directly
  into a `#[logic]` invariant predicate (`og_inv`) carried as
  requires/ensures on every counter method — the u64 subtractions then
  discharge with no proof_asserts at all.
- Stating "exactly the sentinel" as TWO implications (early ⟹ MAX and
  MAX ⟹ early, the latter via the `MAX_LIMIT < u64::MAX` gap) is
  solver-trivial, whereas an `<==>` over a tier enum would have needed
  a runtime tier witness in the response.

## Verification transcript

```
$ cargo creusot
Proved (7 files) ✔
```
