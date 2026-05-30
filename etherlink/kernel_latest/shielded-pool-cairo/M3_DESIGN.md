# M3 — EVM proxy + Tezt T033 dual-interface test (design note)

This document plans the **M3 milestone** from
`docs/cairovm-spec/specs/001-cairovm-runtime/design.md`: the EVM-side
proxy contract that forwards into the Michelson pool via CRAC, plus the
Tezt sandbox test that demonstrates the dual-interface property end-to-end
(deposit via EVM, withdraw via Michelson, double-spend rejection,
independent withdrawal via EVM).

Status: **M3.0a landed** (proxy.sol compiles, bytecode extracted). M3.1–
M3.3 deferred to follow-up sessions — the Tezt scaffolding is non-trivial
and the proof-generation pipeline needs decisions documented below.

---

## What's done (M3.0a)

`contracts/proxy.sol` (and the extracted `contracts/proxy.bin`,
deployedBytecode 2.8 KB).

Stateless EVM contract. One function:

```solidity
function shieldedOp(
    bytes calldata proof,
    bytes32 expectedRoot,
    bytes32 nullifier,
    bytes32 newCommitment,
    uint256 fee
) external;
```

It encodes the arguments as a Micheline pair tree matching the pool's
`%shielded_op` parameter type (right-nested
`pair bytes (pair bytes (pair bytes (pair bytes nat)))`), then dispatches
via the RuntimeGateway precompile (`0xff…07`) using the same
`callMichelson(string,string,bytes)` ABI that `fa12_wrapper.sol` uses for
FA1.2 forwarding.

Cross-runtime atomicity (FR-004) comes for free from the gateway: any
failure on the Michelson side reverts this EVM tx whole.

The Micheline encoding helpers (`_encodeBytes32`, `_encodeNat`,
`_encodePair`, `_zarith`) are lifted from `fa12_wrapper.sol` so the wire
format stays consistent across all EVM-side forwarders.

Build:
```bash
cd contracts/
forge build proxy.sol --use 0.8.29 --no-metadata --via-ir --out _build
python3 -c "import json; b=json.load(open('_build/proxy.sol/ShieldedPoolProxy.json'))['deployedBytecode']['object']; open('proxy.bin','w').write(b.removeprefix('0x'))"
```

> ⚠ forge version drift: the `revm/contracts/predeployed/Makefile`
> requires forge 1.5.0 for byte-stable kernel-bundled bytecode. We
> compiled `proxy.sol` with **forge 0.2.0** because that's the local
> install, and the proxy is a *consumer-deployed* contract (not a
> predeployed/kernel-bundled one), so byte-stability with the kernel
> Makefile isn't load-bearing. If we ever predeploy this proxy in the
> kernel, install 1.5.0 (`foundryup -i 1.5.0`) and rebuild.

---

## What's NOT done (M3.1, M3.2, M3.3)

### M3.1 — Tezt scaffolding (no existing precedent)

Sweep through `etherlink/tezt/tests/` confirms **no Tezt test currently
exercises the cairovm gateway or the cairovm verifier**. T033 will be
the first one. Concretely M3.1 needs:

1. A new file `etherlink/tezt/tests/cairovm_pool.ml` (and `.mli`).
2. A test that:
   - Spins up a sandbox `octez-node` + baker + `tezos-evm-sequencer`.
   - Configures the kernel with cairovm support (verifier crate already
     compiled in; no new kernel flag needed since cairovm gateway is the
     same enshrined `tezosx_gateway` contract just with a `cairovm:` URL).
   - Originates `pool.tz` with storage:
     - `tree_root = the expected_root our M1b proof's public_output[0]`
     - `nullifier_set = empty big_map`
     - `expected_program_hash = blake2s(M1b shielded_op program memory)`
     - `expected_profile_id = 1n`
     - `pending = None`
     - `last_fee = 0n`
   - Deploys `proxy.bin` on the EVM side, constructor arg = the originated
     pool's KT1 string.
   - Submits an EVM tx calling `proxy.shieldedOp(...)` with proof + args.
   - Bakes one block.
   - Asserts:
     - The EVM tx succeeded.
     - The Michelson pool's `nullifier_set` now contains the spent
       nullifier (via an RPC storage read).
     - `pending` is back to `None`.
     - `last_fee = 10`.
3. Tezt registration in `etherlink/tezt/tests/main.ml` (or wherever the
   suite entrypoint sits — confirm in a follow-up).

Estimated wall-clock: one dedicated session, mostly understanding the
sandbox-bring-up patterns in the existing `etherlink/tezt/tests/`
(cross_runtime.ml is 415 KB — there's plenty of precedent for sandbox
setup, just not for the gateway-cairovm path).

### M3.2 — Minimum T033 (single-proof, single-pool)

**Decision (2026-05-30):** the full 4-step T033 from the design doc needs
multiple proofs against a shared pool. Three M1 stubs cumulatively block
this:

1. **Compile-time witness constants** in `shielded_op.cairo` → can't
   prove different transactions without recompile.
2. **`cairo-vm::BuiltinHintProcessor::new_empty()`** in stwo-cairo's
   runner doesn't execute Python `%{ ids.x = program_input['x'] %}`
   hints → the standard Cairo0 witness-driven pattern is blocked
   without extending stwo-cairo's HintProcessor (non-trivial upstream
   patch).
3. **The M1b Merkle is a linear hash chain** (`pedersen(cm, sib_0) →
   pedersen(result, sib_1) → …`, no is_left bits) — for two distinct
   leaves to reach the same root would require a Pedersen collision.

Tried witness-driven in src/shielded_op_v2.cairo (deleted) — the hint
crashed immediately at `%{`. Confirmed blocker (2).

**Scope landed for M3.2:** single proof, single pool. Reuse the existing
`shielded_op_proof.bin` (M1b). The Tezt test demonstrates:

  - Step A: submit the proof via Michelson direct → succeeds, nullifier added.
  - Step B: submit the SAME proof via the EVM proxy → fails on
    `Big_map.mem` (the nullifier is already in the shared set).

This covers the **load-bearing dual-interface property**: a nullifier
spent via one interface cannot be re-spent via the other. The
"independent withdraw of cm_B" step from the original T033 (step 4) is
deferred to a follow-up that lands the real fixes:

  - **M1c (real)**: extend stwo-cairo's HintProcessor (or build a small
    Rust prover-harness crate that calls `adapt()` + `prove_cairo()`
    with witness `Felt252`s built in code, bypassing Cairo0 hints). This
    is the production path anyway — raw cairo-compile + run_and_prove is
    a PoC convenience; real apps use SDK prover wrappers.
  - **Merkle refactor with is_left bits** (M1c+ or M2.2 sibling): real
    binary-tree path semantics so distinct leaves can share a root.
  - **M2.2**: pool's tree_root updates on each insertion.

The three live in the same "stubs → real" arc; landing them all together
naturally extends M3.2 to the full 4-step T033 (= a real M3.3 deferred).

Zero new compute for M3.2 landing.

### M3.3 — The actual T033 assertions

Once M3.1 (scaffolding) and M3.2 (the four proofs) land, T033 is just the
four Tezt steps. Half a session.

---

## Open questions for M3.1 (next session)

1. **EVM-side pool address resolution**: the proxy's `poolAddress`
   constructor arg is the KT1 string of the originated Michelson pool.
   How does the Tezt test get that string into the EVM-side deployment?
   Probably: originate first, capture the address, deploy proxy with it
   as constructor data, use the resulting EVM address as the test's
   shieldedOp target.

2. **Bake cadence**: the EVM tx → CRAC call → Michelson pool → CRAC call
   → cairovm verifier → back through CRAC to the pool → tx receipt all
   need to fit in one Tezos X block. Confirm in
   `etherlink/tezt/tests/cross_runtime.ml` how multi-hop CRAC chains
   bake (probably one block per Tezos cycle, no special handling needed
   since CRAC is synchronous-within-block).

3. **Storage read for nullifier_set assertion**: Tezt has Michelson
   storage RPC helpers (look in `etherlink/tezt/lib/`). How do we
   `Big_map.mem` over the test's big_map ID — RPC `/chains/main/blocks/head/context/big_maps/<id>/<key_hash>` or a higher-level helper?

4. **Profile ID seeding**: `expected_profile_id = 1` is fine for our
   prove params; the registry already has `ProfileId::HIGH = 1`. No
   registry change needed (confirmed in M2 plan).

---

## M3 sub-decomposition (summary)

| Phase | Scope | Status |
|---|---|---|
| **M3.0a** | EVM proxy contract `proxy.sol` + extracted `proxy.bin`. | **DONE** (this commit). |
| **M3.0b** | Optional Rust unit test that asserts the Micheline encoding matches a hand-built reference for known inputs. Nice-to-have, not blocking. | TODO. |
| **M3.1** | Tezt scaffolding: originate `pool.tz`, deploy `proxy.bin`, single happy-path step (the Michelson-side withdraw). | TODO — substantial session. |
| **M3.2** | Reuse existing `shielded_op_proof.bin`; Tezt adds the 2-step demo (Michelson direct succeeds, EVM proxy on same proof fails on double-spend). Demonstrates dual-interface + shared nullifier_set. | Landed at design level (2026-05-30) — implementation rides on M3.1. |
| **M3.3** | Full 4-step T033 (independent withdraw of cm_B as step 4). Deferred until real M1c (HintProcessor extension or Rust prover harness) + real Merkle (is_left bits) + M2.2 (pool tree_root update) all land. Same "stubs → real" arc. | Deferred. |
