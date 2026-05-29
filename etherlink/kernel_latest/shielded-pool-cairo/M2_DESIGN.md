# M2 — Michelson pool contract scaffold (design note)

This document plans the implementation of the **Michelson side of the
shielded pool**: a contract that owns the pool state (tree root + nullifier
set) and dispatches verification through the cairovm gateway. It is the
M2 milestone from `docs/cairovm-spec/specs/001-cairovm-runtime/design.md`.

Status: **plan only, no code committed yet.** Implementation lands in a
follow-up session, ideally with LIGO installed (see § Tooling).

---

## Architectural recap (why two phases)

The Michelson side cannot call the cairovm verifier synchronously and read
the result inline. The gateway protocol on the Michelson side is
**callback-driven**: the contract emits a transfer to the enshrined
`tezosx_gateway` contract's `%call` entrypoint with the verification body
and a *callback contract handle*; the kernel processes the call (calling
into the Rust `cairovm_verifier`), then delivers the response bytes via a
synthetic transfer to the callback.

→ The pool contract is structurally a **two-phase contract**: an outer
entrypoint that initiates the verification and an inner entrypoint that
finalizes the state transition once the verifier has answered. Both phases
run inside one user-initiated operation, so they share the atomicity
journal — any failure rolls everything back (FR-004).

The two phases are stitched together by the contract's own storage: phase
A writes a *pending op* record before emitting the gateway call, phase B
reads + consumes it.

---

## Storage layout

```text
storage:
  tree_root           : bytes32      // current Merkle root over all commitments
  nullifier_set       : big_map bytes32 unit   // every nullifier ever revealed
  expected_program_hash : bytes32    // pinned at origination (GR-2)
  expected_profile_id   : nat        // pinned at origination (GR-3, governed registry)
  fee_recipient        : address     // who receives `fee` on success
  pending              : option pending_op
```

`pending : option pending_op` is the channel between phase A and phase B.
At most one op may be in flight at a time:

```text
pending_op:
  expected_root       : bytes32      // what the caller asserted in phase A
  nullifiers          : list bytes32 // what the caller asserted
  new_commitments     : list bytes32 // what the caller asserted
  fee                 : nat
  fee_payer           : address      // operation sender, for fee debit
```

Reasoning for `option`: contention is impossible inside one operation (no
re-entrancy on Tezos L1), so the channel can only ever hold ≤ 1 record.
After phase B consumes it, it's cleared back to `None`. If phase B never
fires (gateway error), the journal rolls back the entire operation and the
storage write to `pending = Some(...)` is reverted too — leaving storage in
its pre-call state.

---

## Entrypoint signatures

### `%shielded_op` (phase A — user-facing)

```text
parameter
  ( proof              : bytes        // the stwo-cairo proof (extended-binary CairoProof)
  , expected_root      : bytes32      // the caller asserts the proof claims this root
  , nullifiers         : list bytes32 // the caller asserts these are the spent nullifiers
  , new_commitments    : list bytes32 // the caller asserts these are the new commitments
  , fee                : nat          // the caller asserts this fee
  )
```

### `%on_verified` (phase B — internal, called by gateway)

```text
parameter bytes   // the verifier's public_output.concat()
                  // = 128 bytes = 4 felts * 32 bytes BE for the M1b shielded_op program
                  // layout: [expected_root || nullifier || new_commitment || fee]
```

This entrypoint must reject every caller that isn't the
`tezosx_gateway` enshrined contract — Michelson exposes `Tezos.get_sender ()`
which the contract compares against the pinned `GATEWAY_ADDRESS`. (The
kernel will only call this entrypoint via the dispatch path; the sender
check is defense-in-depth against accidental direct invocation.)

---

## Phase A logic (`%shielded_op`)

1. Assert `storage.pending = None` (no in-flight op — defensive; should
   always hold inside one operation).
2. Build the verification envelope:
   `envelope = storage.expected_program_hash || profile_id_le4 || proof`
   where `profile_id_le4` is `storage.expected_profile_id` as 4 LE bytes
   (matching `verify_envelope`'s parsing in
   `cairovm-verifier::cairo::verify_envelope`).
3. Write `pending := Some { expected_root; nullifiers; new_commitments; fee; fee_payer = Tezos.get_sender () }`.
4. Emit a transfer to `tezosx_gateway` `%call` with:
   - `url`            = `"cairovm:/verify"`
   - `headers`        = `[]`
   - `body`           = `envelope`
   - `method`         = `0` (POST — see kernel's `extract_http_call_request`)
   - `callback`       = `Some (Tezos.self "%on_verified" : contract bytes)`
5. Return `[gateway_transfer]`.

---

## Phase B logic (`%on_verified`)

1. Sender check: `assert Tezos.get_sender () = GATEWAY_ADDRESS`.
2. Pull `pending` from storage; `assert pending = Some p; storage.pending := None`.
3. Decode the bytes parameter as four 32-byte big-endian felts:
   `[committed_root, committed_nullifier, committed_new_commitment, committed_fee]`.
   Length must be exactly 128; reject otherwise.
4. **Statement-binding** (FR-005, defensive — the verifier already did this):
   - `committed_root            == p.expected_root`           ELSE failwith
   - `committed_nullifier       == p.nullifiers[0]`           ELSE failwith
   - `committed_new_commitment  == p.new_commitments[0]`      ELSE failwith
   - `committed_fee_as_nat      == p.fee`                     ELSE failwith
   (M1b shielded_op program has exactly 1 nullifier + 1 new commitment.
   M1c+ will generalize to lists; the program's output layout changes accordingly.)
5. **Root check**: `committed_root == storage.tree_root` ELSE failwith.
   (The proof attested membership under `committed_root`, so this binds the
   prover's "expected_root" to the pool's *current* root.)
6. **Nullifier uniqueness**: for the single nullifier `nf`,
   `assert not Big_map.mem nf storage.nullifier_set`; then
   `nullifier_set := Big_map.add nf () nullifier_set`.
7. **Merkle update** (M2.2, deferred):
   - M2.0/M2.1: leave `tree_root` unchanged (the new_commitment is *recorded*
     in storage but not folded into the Merkle tree). The pool still
     enforces no-double-spend; what's missing is the next op's ability to
     spend that new commitment. Acceptable for M2.0 demo where we only test
     the one-deposit case.
   - M2.2: append `new_commitment` as a leaf, recompute root.
8. **Fee transfer**: emit a transfer of `fee` mutez from… here a subtle point:
   the Michelson contract doesn't custody tez yet (M1b is shape-only,
   doesn't move value). For M2.0 we'll **skip the fee transfer** and only
   record the `fee` value in a `last_fee` storage slot for the test to
   assert. Real value flow is a separate concern (the design doc § Risks
   mentions "Fee model — who collects, in what asset" as TBD before M3).

---

## Test plan (Rust integration test, kernel-side)

Acceptance criterion for M2.0: **a single shielded-op via the Michelson
side, proven by our M1b stwo-cairo proof, accepted through the gateway and
finalized in the pool contract.**

Fixtures needed (already on disk from M1b):
- `shielded_op_proof.bin` (1.2 MB) — the stwo-cairo proof.
- The program hash (computable from the proof).
- `expected_profile_id` = whatever value the kernel's `profile()` function
  maps to our M1a params. Check `cairovm-verifier::lib::profile` for the
  registry; will likely be `ProfileId::HIGH` or a new id we add.

Test flow:
1. Set up an in-memory kernel context with a registered cairovm verifier.
2. Originate the pool contract (compiled `.tz`) with storage:
   - `tree_root` = the expected root our M1b proof claims (a constant we
     extract from the proof's `public_output[0]` once, then hardcode).
   - `nullifier_set` = empty.
   - `expected_program_hash` = blake2s of the M1b program memory.
   - `expected_profile_id` = the profile our params resolve to.
   - `fee_recipient` = some test address.
   - `pending` = `None`.
3. Send a transfer to the pool's `%shielded_op` with the M1b proof + the
   args matching the public output (extracted from the proof).
4. Run the operation to completion (the kernel drives both phases inside
   one operation).
5. Assert post-state:
   - `pending` is back to `None`.
   - The single nullifier from the proof is now in `nullifier_set`.
   - `tree_root` unchanged (M2.0/M2.1) or updated (M2.2).
6. Negative tests:
   - Wrong `expected_root` arg → phase B rejects, storage unchanged.
   - Wrong `nullifiers` arg → phase B rejects, storage unchanged.
   - Replayed nullifier (re-run the same op) → phase B rejects on
     `Big_map.mem`, storage unchanged after rollback.
   - Wrong `expected_program_hash` in storage → phase B rejects on
     verifier's GR-2 (the kernel verifier raises `ProgramMismatch`).

---

## Tooling

The contract source lives in LIGO (`.mligo`). To compile to Michelson
(`.tz`), install LIGO ≥ 1.10:

```bash
# Static binary (~100 MB):
curl -L -o ~/.local/bin/ligo \
  https://gitlab.com/ligolang/ligo/-/releases/permalink/latest/downloads/ligo
chmod +x ~/.local/bin/ligo
ligo --version
```

LIGO is not in apt and not a Rust dependency. We commit BOTH the `.mligo`
source AND the compiled `.tz` to the worktree (mirroring how
`etherlink/tezos_contracts/exchanger.mligo` + `.tz` are kept side by side),
so contributors who don't have LIGO can still rebuild the kernel + run the
tests.

If installing LIGO turns out to be too heavy a dep, the fallback is raw
Michelson (`.tz` only, no `.mligo`) — but the contract has enough logic
(multi-phase storage, list decoding, big_map membership) that LIGO is the
maintainable choice.

---

## M2 sub-decomposition

| Phase | Scope | Estimated work |
|---|---|---|
| **M2.0** | Contract + test that exercises the **happy path** of a single deposit through the gateway. No Merkle tree update (root stays the same). Skip fee transfer (record `last_fee` only). | One session — install LIGO + write `.mligo` + compile + originate-and-call Rust test. |
| **M2.1** | Add the negative-path tests (wrong expected_root, wrong nullifier, double-spend, wrong program hash). No new contract logic; just exercises existing failwiths. | Half-session. |
| **M2.2** | Implement Merkle tree update: append `new_commitment` as a leaf, recompute `tree_root`. Picks the same depth-4 ordering convention as the Cairo program (smaller felt first). | Half-session — purely Michelson, no kernel changes. |

M2 closes when all three are green.

---

## Resolved decisions (sourced from the codebase)

1. **`expected_profile_id` = `1` (`ProfileId::HIGH`).** Confirmed by
   reading `cairovm-verifier::profile`: id 1 returns the exact
   `FriParams { n_queries: 70, log_blowup_factor: 2, pow_bits: 26,
   fold_step: 3, log_last_layer_degree_bound: 0 }` + `lifting_log_size: 22`
   we calibrated for M1a/M1b. No new registry entry needed; the pool's
   storage just pins `expected_profile_id = 1n`. id 0 is the TzEL-96
   default (n_queries=35, different security level).

2. **HTTP method nat: `1` (POST).** Per the doc comment on
   `extract_http_call_request` in `tezos_execution/src/enshrined_contracts.rs`:
   "Method mapping: 0 = GET, 1 = POST. Other values default to POST."

3. **Callback handle: `Tezos.self("%on_verified") : bytes contract`.**
   Pattern matches `etherlink/tezos_contracts/evm_bridge.mligo` and
   `service_provider.mligo`:
   `let callback = Tezos.self("%on_verified") : bytes contract in
    let callback_opt = Some callback in`.
   Returns `contract bytes` directly (no `Tezos.address` wrapping); the
   gateway `%call` expects `option (contract bytes)` so we wrap with `Some`.

4. **Decoding 4 felts: `Bytes.sub start length b`, 4 times.** LIGO's
   `Bytes.sub` is the standard slice primitive (compiles to Michelson
   `BYTES_SUB`). The body is exactly 128 bytes (4 × 32-byte BE felts);
   reject any other length up front.

5. **Compiled `.tz` location:
   `etherlink/kernel_latest/shielded-pool-cairo/contracts/pool.tz`** (with
   the `pool.mligo` source next to it). Mirrors the
   `etherlink/tezos_contracts/*.{mligo,tz}` convention so the kernel-side
   integration test can `include_str!` the `.tz` as a fixture.
