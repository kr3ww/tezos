# Spike findings — NAC-ALIAS-G7 (alias forwarder redirects value)

**Status:** Proved at model fidelity. `cargo creusot` → `Proved (5 files) ✔`,
no `✘`, no admits, no `#[trusted]` on the core theorems.

## Guarantee

NAC-ALIAS-G7: *"the runtime-agnostic forwarder redirects value so an alias
never custodies tez."* Previously `[pending]`; this spike makes it Proved at
the value-level model fidelity of the recopied Michelson contract.

## Prod source (origin/master)

`etherlink/kernel_latest/tezosx-tezos-runtime/src/alias_forwarder.rs`

- The Michelson forwarding contract, deployed at an EVM address's Tezos alias
  (KT1) — header doc `:13-28`.
- Gateway address `KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw` — `:18`.
- The compiled Micheline binary recopied as `FORWARDER_CODE_HEX` — `:46`.

The `code` block (verbatim, `:16-27`):
```michelson
code { CDR ; DUP ;
       PUSH address "KT18oDJJKXMKhfE1bSuAPGp92pYcwVDiqsPw" ;
       CONTRACT string ;
       IF_NONE { PUSH string "gateway" ; FAILWITH } {} ;
       BALANCE ; DIG 2 ; TRANSFER_TOKENS ;
       NIL operation ; SWAP ; CONS ; PAIR }
```
On any call it emits exactly ONE `TransferTokens` of amount = `BALANCE` (the
contract's full balance) to the gateway, parameter = the stored EVM address —
or `FAILWITH`s if `CONTRACT` cannot resolve the gateway (the whole operation
then reverts and no value moves).

## Theorems (all proved, `src/lib.rs`)

1. **`theorem_g7_forwards_full_balance`** — a SUCCESSFUL run emits exactly one
   operation (`ops.len() == 1`); it is a `TransferTokens` with `amount == b`
   (the full `BALANCE`), `dest == gateway_addr()`, parameter `== evm`; storage
   (the native EVM address) is unchanged. Helpers `forwarded_amount` (= `b`)
   and `alias_retained_after_forward` (= `b - b == 0`) make explicit that the
   alias retains nothing — it never custodies tez.

2. **`theorem_g7_failwith_no_custody`** — modelling `CONTRACT` returning `None`
   (the `IF_NONE` left branch → `FAILWITH`): the operation reverts and the
   alias balance after the call equals its balance before (`b`). A FAILWITH'd
   call moves no tez, so no value is credited-and-stuck. Symmetric clause: when
   the gateway resolves, the result is the single full-balance transfer of
   theorem 1.

3. **`theorem_g7_conservation`** — the successful forward applies equal and
   opposite ledger deltas: alias `-b`, gateway `+b`, sum `0`. The value leaving
   the alias equals the value entering the gateway transfer — redirected, not
   minted or destroyed (`ledger_delta` / `sum2`).

## What this covers — and the honest scope

The forwarder `code` is modelled as a value-level state transformer over the
Michelson stack. Each opcode the contract uses (`CDR`, `DUP`, `PUSH`,
`CONTRACT`, `IF_NONE`, `BALANCE`, `DIG 2`, `TRANSFER_TOKENS`, `NIL operation`,
`SWAP`, `CONS`, `PAIR`) is given its denotation (documented as a stack trace in
`forwarder_ok`'s doc comment). The theorems then prove the contract's *code*
has the redirect behaviour.

**Scope caveat.** This proves the forwarder's CODE behaviour at value-level
model fidelity of the Michelson recopied verbatim from `alias_forwarder.rs`. It
does NOT re-prove the MIR interpreter that executes these opcodes on-chain —
that is michelson-fv's responsibility. Opcode effects are *modelled* here, not
*derived* from the interpreter. The model fidelity rests on the recopy being
faithful to the prod contract source (cited above, line-for-line).

## Solver lesson

- `Int::new(value: i128)` returns `Ghost<Self>`, so it cannot back a
  `const GATEWAY_ADDR: Int = ...`. Use a `#[logic] fn gateway_addr() -> Int`
  with a bare integer literal inside `pearlite!` instead — literals are `Int`
  in logic context.
- Stating each theorem as a `#[logic]` lemma whose `#[ensures]` is the property
  (body `pearlite!{ () }`) lets the SMT backend discharge it directly from the
  definitions of `forwarder_ok` / `run_forwarder`; no manual lemma
  instantiation was needed. All five goals close in one shot
  (`why3find prove -X` → `✔ (1)` each).
