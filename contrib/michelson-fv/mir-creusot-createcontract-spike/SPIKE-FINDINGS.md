# Creusot spike — H3 / A18: `CREATE_CONTRACT` writes no durable cell

**Date:** 2026-06-14
**Question:** A18's hard half (cap-extraction), third and last H3 opcode arm —
does `CREATE_CONTRACT` write durable storage during the opcode? Reading the real
interpreter (`mir/src/interpreter.rs:3180`, `I::CreateContract`) answers no: the
opcode's entire effect is emitted **on the stack**, exactly like
`TRANSFER_TOKENS`. The actual origination (writing the new contract's durable
storage) is deferred to the *runtime* applying the returned
`Operation::CreateContract` — it does not happen inside `interpret`.

**Verdict:** `Proved (4 files) ✔` — no `✘`, no admits, no `#[trusted]` anywhere
in `src/lib.rs`.

## What the real arm does (interpreter.rs:3180)

1. `ctx.gas().consume(CREATE_CONTRACT)` — gas, not durable.
2. `ctx.operation_counter()` — bump the **in-memory** `u128` counter
   (`context.rs:469`, `self.operation_counter += 1`).
3. pop the optional delegate key-hash, the amount (`Mutez`), and the storage.
4. `ctx.origination_counter()` — bump the **in-memory** `u32` counter
   (`context.rs:464`, `self.origination_counter += 1`).
5. `compute_contract_address(ctx.operation_group_hash(), origination_counter)`
   — a **pure function** of the group hash and the origination index
   (`interpreter.rs:3227`: `digest_160(group_hash ++ o_index.to_be_bytes())`).
   Its signature takes no `&Ctx`/durable handle, so it structurally cannot
   touch durable storage.
6. push the fresh `Address` and an `Operation::CreateContract` value onto the
   **stack**.

So the opcode's durable footprint is **empty**: no `LazyWrite`. The fresh
contract's storage is written later, by the runtime applying the emitted
operation.

## What is proved

Faithful to that arm (`Ctx { durable: Vec<i64>, operation_counter: u128,
origination_counter: u32, group_hash: i64 }`; the two `CtxTrait` counter methods
modelled with their real increment-and-return bodies):

- **ZERO durable write:** `(^ctx).durable@ == ctx.durable@` — the durable store
  is byte-for-byte unchanged. *This is the cap-extraction claim.*
- both in-memory counters advance by exactly one
  (`operation_counter + 1`, `origination_counter + 1`);
- the group hash is untouched;
- the stack shrinks net by one (pop 3, push 2);
- the address is derived from in-memory inputs only (`derive_address` takes no
  durable handle).

## Verify

```
cd contrib/michelson-fv/mir-creusot-createcontract-spike
eval $(opam env --switch=/home/saroupille/.local/share/creusot --set-switch)
export PATH=$PATH:$HOME/.cargo/bin:$HOME/.local/share/creusot/bin
timeout 1800 cargo creusot 2>&1 | tail -6
# → Proved (4 files) ✔
```

## Tier / fidelity

Tier B (non-erasing recopy): the durable store is a flat cell vector; the two
counters are the real `u128`/`u32` in-memory fields; the KT1 hash is modelled as
a deterministic function of its two in-memory inputs — the cap-extraction claim
does not depend on the hash internals, only on its purity / no-durable-access.
The executable wiring to the real `interpret` is MIR-UNIFY (Tier A, blocked on
the upstream Creusot ICE).

## H3 status after this spike

The A18 hard-half cap-extraction now has **all three opcode arms** machine-checked:

| Opcode path | Result | Spike |
|---|---|---|
| `TRANSFER_TOKENS` | no durable write | `mir-creusot-transfer-effect-spike` |
| big_map flush (the only durable writer) | confined to the big-map region | `mir-creusot-bigmap-confine-spike` |
| `CREATE_CONTRACT` | no durable write | `mir-creusot-createcontract-spike` (this) |

Every opcode path that could reach durable storage is accounted for: either it
writes nothing, or (the single big_map flush) it writes only inside the big-map
region. Remaining for A18: the executable wiring to the real `interpret`
(MIR-UNIFY).
