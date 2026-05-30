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

### M3.2 — Multiple proofs for the 4 T033 steps

T033 needs **four** distinct stwo-cairo proofs:
- proof₁: deposit commitment cm_A (no nullifiers spent)
- proof₂: withdraw cm_A (reveals nf_A)
- proof₃: double-spend attempt re-using cm_A
- proof₄: independent withdraw of a *different* commitment

Our current `shielded_op.cairo` has **compile-time constants** for the
witness — it only proves one transaction shape. Two paths:

**Path A — Witness-driven inputs (M1c)**

Refactor `shielded_op.cairo` to take its private inputs from the program
input section (so the *same compiled program* proves any transaction shape
when fed different inputs at prove time). Cairo0 supports this via
`%builtins` + an `input_ptr` segment that the runner populates from a
JSON file `--program_input`. The Cairo program reads from `[input_ptr]`,
`[input_ptr+1]`, … and constructs commitments / nullifiers / Merkle paths
from those values.

Effort: ~half a session of Cairo-side refactoring + one prove run per
T033 step (4 × ~5 min ≈ 20 min total compute).

This is the right shape long-term and unblocks every future test.

**Path B — Recompile-per-proof**

Modify `shielded_op.cairo`'s `const` block four times, compile + prove
each (4 × ~4 min compile-then-prove = ~16 min compute), commit four
fixture proofs alongside `m1a_toy_proof.bin` and `shielded_op_proof.bin`.

Effort: less Cairo work but ugly fixture multiplication.

**Recommendation: Path A.** Witness-driven inputs are M1c on the roadmap;
landing them with T033 in mind is the natural move and bundles two
milestones.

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
| **M3.1** | Tezt scaffolding: originate `pool.tz`, deploy `proxy.bin`, single happy-path step (= step 1 of T033). | TODO — substantial session. |
| **M3.2** | Witness-driven `shielded_op.cairo` (= M1c) + 4 fixture proofs for T033 steps 1–4. | TODO — depends on M1c. |
| **M3.3** | Full T033 (4 steps in the Tezt). | TODO — small session once M3.1 + M3.2 land. |
