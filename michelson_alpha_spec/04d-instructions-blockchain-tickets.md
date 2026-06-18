# Michelson Instructions — Blockchain, Contracts, Tickets, Sapling, Events, Address Registry (Tezos protocol `alpha`)

*This is document §4d of the Michelson `alpha` specification, pinned to commit
`fce8dfcf14b7815dad19f87adc036f20dd2966ca` (protocol
`ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment version `17`).
See [README.md](./README.md) for the index and scope.*

Unless an absolute path is given, all `path:line` citations are **relative to**
`src/proto_alpha/lib_protocol`.

This document specifies the instructions that read **blockchain/context state**,
that **produce operations**, that manipulate **tickets**, that perform **Sapling**
verification, that **emit events**, that call **on-chain views**, and that use the
**address registry**.

The deep protocol-level semantics of operation production, ticket bookkeeping,
event delivery, internal-operation ordering, Sapling state, and on-chain view
resolution are described in [§8 Protocol features](./08-protocol-features.md);
this document specifies only what is **observable at the Michelson level** (the
stack effect, the typing rule, the value pushed, and the `None`/failure
conditions) and links to §8 for the rest.

Type properties (comparable, passable, packable, …) are defined in
[§3 Type system](./03-type-system.md). Gas cost entries are named here and
defined in [§5 Gas model](./05-gas-model.md). Errors are catalogued in
[§6 Errors](./06-errors.md).

Conventions: the stack is written **top-on-left**. `⟶` separates the stack
before from the stack after. Gas costs below are given as the **exact milligas**
value or formula consumed by each instruction; see [§5](./05-gas-model.md) for
the gas model, the size metrics used by the formulas, and the rounding rules.

---

## Execution context (the per-call contextual values)

Many instructions in this document simply read one of a small set of
**contextual values** fixed for the duration of a contract call. Each value has
an observable domain; the instruction(s) that surface it are listed below
(`script_typed_ir.ml:42-61`, `apply.ml:566-589`).

| Contextual value | Observable domain | Surfaced by |
|-------|--------|-------------|
| sender | an **address** (destination + entrypoint); the immediate caller of this contract | `SENDER` |
| source | an **address** of an *implicit account*; the external account that signed and pays for the whole operation chain | `SOURCE` |
| self | the **address** of the contract currently executing (an originated `KT1…` contract); also the ticketer of `TICKET` and the caller in `VIEW`/`TRANSFER_TOKENS`/`CREATE_CONTRACT` | `SELF`, `SELF_ADDRESS` |
| amount | a quantity of **mutez** (an integer in `[0, 2⁶³ − 1]`); the amount transferred to this call | `AMOUNT` |
| balance | a quantity of **mutez** (an integer in `[0, 2⁶³ − 1]`); the balance of `self` **after** crediting `amount` | `BALANCE` |
| chain id | a **4-byte** chain identifier | `CHAIN_ID` |
| now | a **timestamp** (an arbitrary-precision integer count of seconds since the Unix epoch, possibly negative); see `NOW` below | `NOW` |
| level | a **natural number** (arbitrary precision, `≥ 0`); the current block level | `LEVEL` |

The `balance` value is read **after** the call amount has been credited to
`self`, so during execution `BALANCE` already includes `AMOUNT`.

---

## 1. Context / blockchain state

All instructions in this section are *nullary on the input stack*: they push one
value on top of an arbitrary stack `S`.

### `AMOUNT`

- **Syntax**: `AMOUNT`
- **Typing**: `S ⟶ mutez : S` (`script_ir_translator.ml:4423`)
- **Semantics**: pushes the contextual *amount* value — the mutez amount
  transferred to the current call (`script_interpreter.ml:1383`).
- **Errors**: none beyond gas.
- **Gas**: `10` milligas (constant). See [§5](./05-gas-model.md).
- **Notes**: —

### `BALANCE`

- **Syntax**: `BALANCE`
- **Typing**: `S ⟶ mutez : S` (`script_ir_translator.ml:4433`)
- **Semantics**: pushes the contextual *balance* value
  (`script_interpreter.ml:1326-1330`). This is the balance of the current
  contract **including** the amount just transferred to it.
- **Gas**: `10` milligas (constant). See [§5](./05-gas-model.md).

### `NOW`

- **Syntax**: `NOW`
- **Typing**: `S ⟶ timestamp : S` (`script_ir_translator.ml:4412`)
- **Semantics**: pushes the contextual *now* value
  (`script_interpreter.ml:1333`). It is the timestamp of the predecessor block
  plus the `minimal_block_delay` protocol constant, i.e. the **earliest time at
  which the current block could legitimately be timestamped**, not wall-clock
  time (`script_timestamp.ml:62-66`).
- **Gas**: `10` milligas (constant). See [§5](./05-gas-model.md).

### `LEVEL`

- **Syntax**: `LEVEL`
- **Typing**: `S ⟶ nat : S` (`script_ir_translator.ml:4438`)
- **Semantics**: pushes the contextual *level* value
  (`script_interpreter.ml:1331`): the level of the current block, as a
  non-negative `nat` (`apply.ml:582-585`).
- **Gas**: `10` milligas (constant). See [§5](./05-gas-model.md).

### `CHAIN_ID`

- **Syntax**: `CHAIN_ID`
- **Typing**: `S ⟶ chain_id : S` (`script_ir_translator.ml:4428`)
- **Semantics**: pushes the contextual *chain id* value (a 4-byte chain
  identifier) of the chain running the contract, distinguishing mainnet from test
  chains (`script_interpreter.ml:1469-1472`).
- **Gas**: `15` milligas (constant). See [§5](./05-gas-model.md).

### `MIN_BLOCK_TIME`

- **Syntax**: `MIN_BLOCK_TIME`
- **Typing**: `S ⟶ nat : S` (`script_ir_translator.ml:4417`)
- **Semantics**: pushes the `minimal_block_delay` protocol constant, expressed in
  seconds, as a non-negative `nat` (`script_interpreter.ml:1335-1344`).
- **Gas**: `20` milligas (constant). See [§5](./05-gas-model.md).

### `TOTAL_VOTING_POWER`

- **Syntax**: `TOTAL_VOTING_POWER`
- **Typing**: `S ⟶ nat : S` (`script_ir_translator.ml:4448`)
- **Semantics**: reads the chain state and pushes the total voting power of all
  delegates at the current voting period, as a non-negative `nat`
  (`script_interpreter.ml:1483-1489`).
- **Gas**: `450` milligas (constant). See [§5](./05-gas-model.md).

### `VOTING_POWER`

- **Syntax**: `VOTING_POWER`
- **Typing**: `key_hash : S ⟶ nat : S` (`script_ir_translator.ml:4443`)
- **Semantics**: pops a `key_hash`, reads the chain state and pushes the voting
  power of the corresponding delegate at the current voting period, as a
  non-negative `nat` (`script_interpreter.ml:1474-1482`). If the key hash is not
  a delegate with voting power the result is `0` (see §8).
- **Gas**: `640` milligas (constant). See [§5](./05-gas-model.md).
- **Notes**: The input `key_hash` is interpreted as the implicit account of that
  key hash (`script_interpreter.ml:1476-1477`).

### `SELF`

- **Syntax**: `SELF` or `SELF %entrypoint`
- **Typing**: `S ⟶ contract ty : S` where `ty` is the parameter type of the
  selected entrypoint (`script_ir_translator.ml:4465-4493`).
- **Semantics**: the annotation (parsed *lax*) selects an entrypoint of the
  **current contract**; if absent, the default entrypoint is used. The
  typechecker resolves the entrypoint against the contract's own parameter type;
  the resulting type `ty` is the entrypoint's argument type. At runtime, pushes a
  typed contract value designating the current contract (the contextual *self*
  address) restricted to the selected entrypoint, with parameter type `ty`
  (`script_interpreter.ml:1373-1378`).
- **Errors**: typechecking fails if the entrypoint does not exist on the current
  contract, or with `Forbidden_instr_in_context` if `SELF` appears inside a
  **lambda**, in pushed `Data`, or inside a **view** (`script_ir_translator.ml:4468-4477`).
  See [§6](./06-errors.md).
- **Gas**: `10` milligas (constant). See [§5](./05-gas-model.md).
- **Notes**: The entrypoint annotation is parsed *lax* (an empty/`default`
  annotation is allowed), unlike `CONTRACT` which is *strict*.

### `SELF_ADDRESS`

- **Syntax**: `SELF_ADDRESS`
- **Typing**: `S ⟶ address : S` (`script_ir_translator.ml:4494`)
- **Semantics**: pushes the address of the current contract (the contextual
  *self* originated contract) with the **default** entrypoint
  (`script_interpreter.ml:1379-1382`). Always uses the default entrypoint;
  allowed inside views (unlike `SELF`).
- **Gas**: `10` milligas (constant). See [§5](./05-gas-model.md).

### `SENDER`

- **Syntax**: `SENDER`
- **Typing**: `S ⟶ address : S` (`script_ir_translator.ml:4460`)
- **Semantics**: pushes the contextual *sender* address with the **default**
  entrypoint (`script_interpreter.ml:1369-1372`). The sender is the **immediate
  caller**: for a top-level transaction it is the source account; for an internal
  call it is the contract (or other destination) that emitted the internal
  operation. Its destination may be any kind of address — an implicit account, an
  originated contract, a smart rollup, etc.
- **Gas**: `10` milligas (constant). See [§5](./05-gas-model.md).

### `SOURCE`

- **Syntax**: `SOURCE`
- **Typing**: `S ⟶ address : S` (`script_ir_translator.ml:4455`)
- **Semantics**: pushes the contextual *source* address — the implicit account
  that signed and pays for the whole operation — with the **default** entrypoint
  (`script_interpreter.ml:1365-1368`). It is constant across the entire chain of
  internal operations triggered by that manager operation.
- **Gas**: `10` milligas (constant). See [§5](./05-gas-model.md).

> **SENDER vs SOURCE (exact):** `SOURCE` is always an *implicit account* (the
> external signer/payer) and is **invariant** throughout the whole call chain.
> `SENDER` is the *immediate caller* and changes at each internal call: it equals
> `SOURCE` only for the first contract in the chain (called directly by the
> source). In any deeper call, `SENDER` is the contract that issued the internal
> `TRANSFER_TOKENS`. `SOURCE` is necessarily an implicit account; `SENDER` may be
> any `Destination`.

---

## 2. Contract handling

### `ADDRESS`

- **Syntax**: `ADDRESS`
- **Typing**: `contract ty : S ⟶ address : S` (`script_ir_translator.ml:4254`)
- **Semantics**: extracts the destination and entrypoint from the typed contract
  value and pushes the corresponding `address`
  (`script_interpreter.ml:1213-1218`). The entrypoint embedded in the contract
  value is **preserved** in the resulting address.
- **Gas**: `10` milligas (constant). See [§5](./05-gas-model.md).

### `CONTRACT ty`

- **Syntax**: `CONTRACT ty` or `CONTRACT %entrypoint ty`
- **Typing**: `address : S ⟶ option (contract ty) : S`
  (`script_ir_translator.ml:4259-4268`). `ty` must be a **passable** type
  (`parse_passable_ty`).
- **Semantics** (`script_interpreter.ml:1219-1241`):
  1. **Entrypoint reconciliation.** Let `addr.entrypoint` be the entrypoint of the
     input address and `instr.entrypoint` be the annotation on the instruction
     (parsed *strict*, default if absent). The effective entrypoint is chosen as:
     - if `addr.entrypoint` is `default` → use `instr.entrypoint`;
     - else if `instr.entrypoint` is `default` → use `addr.entrypoint`;
     - else (both non-default) → result is **`None`** immediately.
  2. **Resolution and type-check.** With the effective entrypoint, the address's
     destination is resolved against `ty`. This yields `Some contract` when the
     destination exists and its entrypoint's parameter type is compatible with
     `ty`, and `None` otherwise (e.g. the destination does not exist, the
     entrypoint does not exist, or the types do not match).
- **`None` conditions (exact):** both the address entrypoint and the instruction
  entrypoint are non-default and differ; **or** resolution fails to find a
  matching, well-typed contract/entrypoint. Otherwise `Some`.
- **Errors**: `CONTRACT` itself does not fail at runtime on a missing/ill-typed
  contract — it returns `None`. Type errors on `ty` are reported at typechecking.
  See [§6](./06-errors.md).
- **Gas**: `30` milligas (constant) plus the gas consumed by resolving the
  contract. Resolution checks existence of the destination via a carbonated
  storage read (`contract_exists`, a read of `read_bytes:8` at `path_length:4`;
  see [§5 §C.6/§C.10](./05-gas-model.md)) and decoding/type-comparison costs.
- **Notes**: the instruction's entrypoint annotation is parsed *strict*.

### `IMPLICIT_ACCOUNT`

- **Syntax**: `IMPLICIT_ACCOUNT`
- **Typing**: `key_hash : S ⟶ contract unit : S` (`script_ir_translator.ml:4308`)
- **Semantics**: pushes a typed contract value for the implicit account of the
  given key hash, with parameter type `unit`
  (`script_interpreter.ml:1249-1254`). The account need not exist yet;
  transferring to it allocates it.
- **Gas**: `10` milligas (constant). See [§5](./05-gas-model.md).

### `IS_IMPLICIT_ACCOUNT`

- **Syntax**: `IS_IMPLICIT_ACCOUNT`
- **Typing**: `address : S ⟶ option key_hash : S` (`script_ir_translator.ml:4313-4317`)
- **Semantics** (`script_interpreter.ml:1255-1264`): inspects the address's
  destination. If it is an implicit account, pushes `Some` of its key hash; for
  any other destination (originated contract, smart rollup, ZK rollup, …) pushes
  `None`. The address's entrypoint is ignored.
- **Errors**: none beyond gas.
- **Gas**: `10` milligas (constant). See [§5](./05-gas-model.md).
- **Notes**: **Confirmed present and active** in protocol `alpha`
  (`michelson_v1_primitives.ml:75,293,458`); no feature flag gates it.

---

## 3. Operation-producing instructions

These push an `operation` value (and, for `CREATE_CONTRACT`, also an `address`).
The operation does **not** execute immediately: it is appended to the list the
contract returns, and the operations are executed afterwards in the order
prescribed in [§8](./08-protocol-features.md) (counters, internal-operation
nonces, and ordering are specified there). Below we specify only the stack effect
and the *contents* of the produced operation.

### `TRANSFER_TOKENS`

- **Syntax**: `TRANSFER_TOKENS`
- **Typing**: `param : mutez : contract param : S ⟶ operation : S`
  (`script_ir_translator.ml:4291-4298`). The top value's type must equal the
  contract's parameter type.
- **Semantics**: builds an internal transaction operation transferring the given
  `mutez` to the destination/entrypoint embedded in the `contract` value, with
  payload `param` (`script_interpreter.ml:1242-1248`). The produced operation's
  *sender* is the current contract (the contextual *self*). The lazy storage diff
  of the parameter is computed and attached. Details in §8.
- **Errors**: forbidden inside a view (`script_ir_translator.ml:4293`). Runtime
  failures (e.g. balance) occur when the operation is *applied*, not when it is
  pushed. See [§6](./06-errors.md).
- **Gas**: `60` milligas (constant) plus the serialization cost of the parameter
  value. See [§5](./05-gas-model.md).

### `SET_DELEGATE`

- **Syntax**: `SET_DELEGATE`
- **Typing**: `option key_hash : S ⟶ operation : S` (`script_ir_translator.ml:4299-4305`)
- **Semantics**: builds an internal delegation operation
  (`script_interpreter.ml:1306-1325`). `Some kh` sets the current contract's
  delegate to the corresponding implicit account; `None` removes the delegate.
  The operation's sender is the current contract (the contextual *self*
  originated contract). A fresh internal nonce is allocated.
- **Errors**: forbidden inside a view. Delegation validity is checked at
  application time. See [§6](./06-errors.md).
- **Gas**: `60` milligas (constant). See [§5](./05-gas-model.md).

### `CREATE_CONTRACT { ... }`

- **Syntax**: `CREATE_CONTRACT { parameter ...; storage ...; code ...; [view ...] }`
  — exactly **one** sequence argument: the full script of the contract to
  originate.
- **Typing**: `option key_hash : mutez : storage : S ⟶ operation : address : S`
  (`script_ir_translator.ml:4333-4411`). The third stack element's type must equal
  the originated contract's declared `storage` type.
- **Semantics** (`script_interpreter.ml:1290-1305`): the inline script is fully
  parsed and typechecked at *typechecking* time (the script must be
  well-formed/well-typed and its `storage` type must match the initial storage on
  the stack). At runtime it:
  - pops `delegate : option key_hash`, `credit : mutez`, `init : storage`;
  - originates a new contract with that code, initial storage `init`, balance
    `credit`, and optional delegate;
  - pushes an `operation` describing the origination **and** the **address of the
    newly originated contract**, with the **default** entrypoint.
  The originated address is determined deterministically from the origination
  nonce (see §8). The pushed address designates a `KT1…` contract that becomes
  reachable within the same execution.
- **Errors**: forbidden inside a view (`script_ir_translator.ml:4337`).
  Ill-typed/ill-formed inline scripts fail at typechecking (`Ill_typed_contract`,
  `Ill_formed_type`). See [§6](./06-errors.md).
- **Gas**: `60` milligas (constant) plus the cost of parsing/typechecking the
  inline script. See [§5](./05-gas-model.md).
- **Notes**: the legacy `manager`/`spendable`/`delegatable` arguments were removed;
  only the script argument remains.

### `CREATE_ACCOUNT` (deprecated — rejected)

- **Status (exact)**: **rejected at typechecking** for *all* stacks. The
  typechecker matches `Prim (_, I_CREATE_ACCOUNT, _, _)` unconditionally and
  fails with `Deprecated_instruction I_CREATE_ACCOUNT`
  (`script_ir_translator.ml:4306-4307`). It cannot be used (not even in legacy
  mode) and has no runtime semantics.
- **Errors**: `Deprecated_instruction`. See [§6](./06-errors.md).

### `EMIT`

- **Syntax**: `EMIT %tag` (type inferred from the stack) or `EMIT %tag ty`
  (explicit event type).
- **Typing**: `a : S ⟶ operation : S` where `a` is the event payload type
  (`script_ir_translator.ml:4675-4696`). The payload type must be **packable**
  (with contract types disallowed in the no-type form). The `%tag` annotation is
  parsed *strict*.
- **Semantics**: pushes an internal "event" operation carrying the payload value
  together with its type and tag (`script_interpreter.ml:1702-1713`). Events have
  no contract recipient; they are recorded in the operation result for off-chain
  consumers. Full event semantics in [§8](./08-protocol-features.md).
- **Errors**: non-packable payload type rejected at typechecking. See [§6](./06-errors.md).
- **Gas**: `30` milligas (constant) plus the cost of serializing the payload's
  type. See [§5](./05-gas-model.md).

---

## 4. On-chain views

### `VIEW name ty`

- **Syntax**: `VIEW <string-name> <output-type>`
- **Typing**: `input : address : S ⟶ option ty : S`
  (`script_ir_translator.ml:4269-4290`). `name` is a string literal (the view
  name), `ty` is the expected output type; the top of the stack is the view's
  input, below it the `address` of the contract to call.
- **Semantics**: performs a **read-only synchronous call** to the named view of
  the contract at the given address with the supplied input
  (`script_interpreter.ml:1279-1289`). On success pushes `Some result`; pushes
  `None` when the call cannot be performed:
  - the destination contract does not exist or has no view of that name;
  - the input type does not match the view's declared input type;
  - the declared output type of the view does not match `ty`;
  - the view's own execution fails (e.g. it itself raises), or recursion-depth
    limits are reached.
  A view runs in a restricted typing context (no operation-producing or stateful
  instructions); see [§8](./08-protocol-features.md) for the precise read-only
  rules and the propagated contextual values (the calling contract becomes the
  view's `SENDER`).
- **Gas**: `1460` milligas (constant) plus the gas consumed by the view's body.
  See [§5](./05-gas-model.md).

---

## 5. Tickets

Ticket *amounts* are strictly positive naturals: every ticket carries an amount
with the invariant **amount > 0** (`ticket_amount.ml:28-31`). This invariant
drives the `None`/failure conditions below. The deep ticket model (ownership
transfer, balances, the ticket table) is in [§8](./08-protocol-features.md).

### `TICKET`

- **Syntax**: `TICKET`
- **Typing**: `a : nat : S ⟶ option (ticket a) : S` (`script_ir_translator.ml:4610-4617`).
  `a` must be a **comparable** type.
- **Semantics** (`script_interpreter.ml:1630-1637`): pops the contents `a` and the
  amount `nat`. If the amount is `> 0`, pushes `Some` of a ticket with that
  contents and amount whose ticketer is the current contract (the contextual
  *self*). If the amount is **`0`**, pushes **`None`**.
- **Gas**: `10` milligas (constant). See [§5](./05-gas-model.md).
- **Notes**: the ticketer is always the current contract.

### `TICKET_DEPRECATED`

- **Syntax**: `TICKET_DEPRECATED`
- **Typing**: `a : nat : S ⟶ ticket a : S` (note: **not** wrapped in `option`)
  (`script_ir_translator.ml:4618-4629`). Only accepted in **legacy** mode;
  otherwise fails at typechecking with `Deprecated_instruction
  I_TICKET_DEPRECATED`. `a` must be comparable.
- **Semantics** (`script_interpreter.ml:1622-1629`): pops contents and amount. If
  amount `> 0`, pushes the ticket directly (ticketer = current contract). If
  amount is **`0`**, it **fails** at runtime with
  `Forbidden_zero_ticket_quantity` (it does not return an option).
- **Errors**: `Forbidden_zero_ticket_quantity` on zero amount;
  `Deprecated_instruction` if used outside legacy mode. See [§6](./06-errors.md).
- **Gas**: `10` milligas (constant, same as `TICKET`). See [§5](./05-gas-model.md).
- **Notes**: superseded by `TICKET`; kept only for legacy script parsing.

### `READ_TICKET`

- **Syntax**: `READ_TICKET`
- **Typing**: `ticket a : S ⟶ pair address (pair a nat) : ticket a : S`
  (`script_ir_translator.ml:4630-4639`). The output is a right-nested triple
  `pair address (pair a nat)`. The **original ticket is left on the stack** (it
  is duplicated, not consumed).
- **Semantics** (`script_interpreter.ml:1638-1646`): pushes
  `(addr, (contents, amount))` where `addr` is the ticketer's address (default
  entrypoint) and `amount` is the ticket's positive amount as a `nat`. The ticket
  itself stays underneath.
- **Gas**: `10` milligas (constant). See [§5](./05-gas-model.md).

### `SPLIT_TICKET`

- **Syntax**: `SPLIT_TICKET`
- **Typing**: `ticket a : pair nat nat : S ⟶ option (pair (ticket a) (ticket a)) : S`
  (`script_ir_translator.ml:4640-4650`).
- **Semantics** (`script_interpreter.ml:1647-1664`): given a ticket and a pair of
  requested amounts `(amount_a, amount_b)`, pushes `Some (ticket_a, ticket_b)`
  (with amounts `amount_a`, `amount_b` and the same ticketer/contents) **iff
  both** of `amount_a` and `amount_b` are `> 0` **and** `amount_a + amount_b`
  equals the original ticket's amount exactly. Otherwise pushes **`None`** (this
  covers a zero requested amount or a sum that does not match).
- **Gas**: `(max(s₁, s₂) >> 1) + 40` milligas, where `s₁`, `s₂` are the byte
  sizes of the two requested amounts and `>>` is integer right-shift (`>> 1` =
  floor-divide by 2). See [§5](./05-gas-model.md).

### `JOIN_TICKETS`

- **Syntax**: `JOIN_TICKETS`
- **Typing**: `pair (ticket a) (ticket a) : S ⟶ option (ticket a) : S`
  (`script_ir_translator.ml:4651-4668`). Both tickets must have the same contents
  type.
- **Semantics** (`script_interpreter.ml:1665-1685`): pushes `Some` of a single
  ticket with summed amount **iff** the two tickets have the **same ticketer**
  *and* **equal contents** (compared with `compare_comparable`). Otherwise pushes
  **`None`**. The summed amount is always `> 0` since each input amount is `> 0`.
- **Gas**: `(w >> 4) + (w >> 6) + (w >> 9) + 90` milligas, where `w` is the
  maximum of the byte sizes of the two ticket amounts and `>>` is integer
  right-shift. See [§5](./05-gas-model.md).

---

## 6. Sapling

Sapling state and transaction encoding, the anti-replay string, and the shielded
pool semantics are in [§8](./08-protocol-features.md). Here we give the stack
effects and the **exact** return types.

### `SAPLING_EMPTY_STATE {ms}`

- **Syntax**: `SAPLING_EMPTY_STATE <memo_size>`
- **Typing**: `S ⟶ sapling_state ms : S` (`script_ir_translator.ml:3539-3546`),
  where `ms` is the literal memo size argument.
- **Semantics**: pushes a fresh empty Sapling state with the given memo size
  (`script_interpreter.ml:1428-1430`).
- **Gas**: `300` milligas (constant). See [§5](./05-gas-model.md).

### `SAPLING_VERIFY_UPDATE`

- **Syntax**: `SAPLING_VERIFY_UPDATE`
- **Typing (current, non-deprecated form)**:
  `sapling_transaction ms : sapling_state ms : S ⟶ option (pair bytes (pair int (sapling_state ms))) : S`
  (`script_ir_translator.ml:3566-3581`). The transaction and the state memo sizes
  must match (`memo_size_eq`). **Confirmed return type:** the result is
  `option (pair bytes (pair int sapling_state))` — the option wraps a pair whose
  first component is `bytes` (the transaction's `bound_data`) and whose second is
  `pair int sapling_state` (the balance change as `int`, and the updated state).
- **Semantics** (`script_interpreter.ml:1431-1451`): verifies the transaction
  against the state with an anti-replay string formed by concatenating the
  base58check encodings of the current contract's address and of the chain id. On
  success pushes `Some (bound_data, (balance, new_state))`; on verification
  failure pushes `None`.
- **Legacy/deprecated form**: when the top is a deprecated Sapling transaction
  and the script is in **legacy** mode, the result type is instead
  `option (pair int (sapling_state ms))` (no `bytes` field)
  (`script_ir_translator.ml:3547-3565`, `script_interpreter.ml:1452-1468`).
  Outside legacy mode the deprecated transaction type is rejected with
  `Deprecated_instruction T_sapling_transaction_deprecated`.
- **Gas**: `(s₁ · 5767168) + (s₂ · 4718592) + 432500` milligas for the
  verification, **plus** the cost of hashing the bound data,
  `(bd >> 3) + bd + 430` milligas. Here `s₁` is the number of transaction inputs,
  `s₂` the number of outputs, `bd` the byte size of the bound data, and `>>` is
  integer right-shift. See [§5](./05-gas-model.md).

---

## 7. Address registry

The address registry is a protocol table mapping each address destination to a
dense, monotonically-increasing natural index, exposed through two instructions.
**Both are present and active in protocol `alpha`** (primitives registered at
`michelson_v1_primitives.ml:164-165,382-383,547-548`); the typechecker accepts
them unconditionally (`script_ir_translator.ml:4318-4332`) — there is **no
feature flag** gating them at the Michelson level.

The underlying counter is non-negative by construction; if the protocol ever
returned a negative counter both instructions fail with
`Address_registry_invalid_counter` (`script_address_registry.ml:8-20`), a
"should-never-happen" guard.

### `INDEX_ADDRESS`

- **Syntax**: `INDEX_ADDRESS`
- **Typing**: `address : S ⟶ nat : S` (`script_ir_translator.ml:4318-4326`).
- **Semantics** (`script_interpreter.ml:1265-1271`, `script_address_registry.ml:22-41`):
  looks up the address's destination in the registry, **inserting it if
  missing**, and pushes its index as a `nat`. If the address was newly added, a
  registry diff is recorded so the insertion becomes part of the operation's
  effects. This instruction is **stateful** (it can mutate the registry), and the
  index returned is stable across calls for a given destination. The address's
  entrypoint is ignored (only the destination is used).
- **Errors**: `Address_registry_invalid_counter` (theoretical). Forbidden inside
  a **view** (`script_ir_translator.ml:4320-4322`), because it is stateful and
  views must be read-only. See [§6](./06-errors.md).
- **Gas**: `3480` milligas (constant). See [§5](./05-gas-model.md).

### `GET_ADDRESS_INDEX`

- **Syntax**: `GET_ADDRESS_INDEX`
- **Typing**: `address : S ⟶ option nat : S` (`script_ir_translator.ml:4327-4332`).
- **Semantics** (`script_interpreter.ml:1272-1278`, `script_address_registry.ml:43-57`):
  a **read-only** lookup of the address's destination in the registry. Pushes
  `Some index` if the destination is already registered, and **`None`** if it has
  never been indexed. It does **not** insert the address (contrast
  `INDEX_ADDRESS`). The address's entrypoint is ignored.
- **Errors**: `Address_registry_invalid_counter` (theoretical). **Allowed inside
  views** (it is read-only). See [§6](./06-errors.md).
- **Gas**: `530` milligas (constant). See [§5](./05-gas-model.md).

---

## Cross-references

- Type properties and the type grammar: [§3 Type system](./03-type-system.md).
- Gas cost entries named above: [§5 Gas model](./05-gas-model.md).
- Error identifiers (`Deprecated_instruction`, `Forbidden_zero_ticket_quantity`,
  `Forbidden_instr_in_context`, `Address_registry_invalid_counter`, …):
  [§6 Errors](./06-errors.md).
- Operations, tickets bookkeeping, Sapling pool, events, on-chain views,
  internal-operation ordering, originated-address derivation:
  [§8 Protocol features](./08-protocol-features.md).
