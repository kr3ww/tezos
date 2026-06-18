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
before from the stack after. Typing and runtime semantics are taken from
`script_ir_translator.ml` (the typechecker) and `script_interpreter.ml` (the
interpreter).

---

## Execution context (the `step_constants` record)

Many instructions in this document simply return a field of the per-execution
`step_constants` record. The record is defined at `script_typed_ir.ml:42-61` and
populated, for a transaction to a smart contract, at `apply.ml:566-589`:

| Field | Set to | Surfaced by |
|-------|--------|-------------|
| `sender` (`Destination.t`) | the caller of this contract | `SENDER` |
| `payer` (implicit account) | the implicit account that paid for / initiated the whole operation chain | `SOURCE` |
| `self` (`Contract_hash.t`) | the address of the contract currently executing | `SELF`, `SELF_ADDRESS`, ticketer of `TICKET`, caller in `VIEW`/`TRANSFER_TOKENS`/`CREATE_CONTRACT` |
| `amount` (`Tez.t`) | the amount transferred to this call | `AMOUNT` |
| `balance` (`Tez.t`) | the balance of `self` **after** crediting `amount` | `BALANCE` |
| `chain_id` (`Chain_id.t`) | the chain id | `CHAIN_ID` |
| `now` (`Script_timestamp.t`) | see `NOW` below | `NOW` |
| `level` (`Script_int.n num`) | current block level | `LEVEL` |

`balance` is read from `Contract.get_balance` **after** `transfer_from_any_address`
credits the call amount (`apply.ml:575-580`), so during execution `BALANCE`
already includes `AMOUNT`.

---

## 1. Context / blockchain state

All instructions in this section are *nullary on the input stack*: they push one
value on top of an arbitrary stack `S`.

### `AMOUNT`

- **Syntax**: `AMOUNT`
- **Typing**: `S ⟶ mutez : S` (`script_ir_translator.ml:4423`)
- **Semantics**: pushes `sc.amount`, the mutez amount transferred to the current
  call (`script_interpreter.ml:1383`).
- **Errors**: none beyond gas.
- **Gas**: `cost_N_IAmount` (`michelson_v1_gas.ml:467`). See [§5](./05-gas-model.md).
- **Notes**: —

### `BALANCE`

- **Syntax**: `BALANCE`
- **Typing**: `S ⟶ mutez : S` (`script_ir_translator.ml:4433`)
- **Semantics**: pushes `sc.balance` (`script_interpreter.ml:1326-1330`). This is
  the balance of the current contract **including** the amount just transferred
  to it.
- **Gas**: `cost_N_IBalance` (`michelson_v1_gas.ml:469`).

### `NOW`

- **Syntax**: `NOW`
- **Typing**: `S ⟶ timestamp : S` (`script_ir_translator.ml:4412`)
- **Semantics**: pushes `sc.now` (`script_interpreter.ml:1333`). The value is
  computed (`script_timestamp.ml:62-66`) as
  `predecessor_block_timestamp + minimal_block_delay`, i.e. the **earliest time
  at which the current block could legitimately be timestamped**, not wall-clock
  time. `minimal_block_delay` is the protocol constant of the same name.
- **Gas**: `cost_N_INow` (`michelson_v1_gas.ml:455`).

### `LEVEL`

- **Syntax**: `LEVEL`
- **Typing**: `S ⟶ nat : S` (`script_ir_translator.ml:4438`)
- **Semantics**: pushes `sc.level` (`script_interpreter.ml:1331`), the level of
  the current block, as a `nat` (`apply.ml:582-585`: `Level.current ctxt`, taken
  absolute value — always non-negative in practice).
- **Gas**: `cost_N_ILevel` (`michelson_v1_gas.ml:453`).

### `CHAIN_ID`

- **Syntax**: `CHAIN_ID`
- **Typing**: `S ⟶ chain_id : S` (`script_ir_translator.ml:4428`)
- **Semantics**: pushes `Script_chain_id.make sc.chain_id` (`script_interpreter.ml:1469-1472`),
  the chain id of the chain running the contract (distinguishes mainnet from test
  chains).
- **Gas**: `cost_N_IChainId`.

### `MIN_BLOCK_TIME`

- **Syntax**: `MIN_BLOCK_TIME`
- **Typing**: `S ⟶ nat : S` (`script_ir_translator.ml:4417`)
- **Semantics**: pushes the `minimal_block_delay` protocol constant in seconds,
  as a `nat` (`script_interpreter.ml:1335-1344`:
  `Constants.minimal_block_delay ctxt |> Period.to_seconds |> Script_int.of_int64 |> abs`).
- **Gas**: `cost_N_IMin_block_time` (`michelson_v1_gas.ml:457`).

### `TOTAL_VOTING_POWER`

- **Syntax**: `TOTAL_VOTING_POWER`
- **Typing**: `S ⟶ nat : S` (`script_ir_translator.ml:4448`)
- **Semantics**: pushes the total voting power of all delegates at the current
  voting period, as a `nat` (`script_interpreter.ml:1483-1489`:
  `Vote.get_total_voting_power ctxt`, taken absolute value).
- **Gas**: `cost_N_ITotal_voting_power` (`michelson_v1_gas.ml:353`).

### `VOTING_POWER`

- **Syntax**: `VOTING_POWER`
- **Typing**: `key_hash : S ⟶ nat : S` (`script_ir_translator.ml:4443`)
- **Semantics**: pops a `key_hash`, pushes the voting power of the corresponding
  delegate at the current voting period, as a `nat`
  (`script_interpreter.ml:1474-1482`: `Vote.get_voting_power ctxt key_hash`,
  taken absolute value). If the key hash is not a delegate with voting power the
  result is `0` (governed by `Vote.get_voting_power`, in §8).
- **Gas**: `cost_N_IVoting_power` (`michelson_v1_gas.ml:351`).
- **Notes**: The input `key_hash` is interpreted as an implicit account
  (`Implicit_account_repr.Forbidden.of_pkh`, `script_interpreter.ml:1476-1477`).

### `SELF`

- **Syntax**: `SELF` or `SELF %entrypoint`
- **Typing**: `S ⟶ contract ty : S` where `ty` is the parameter type of the
  selected entrypoint (`script_ir_translator.ml:4465-4493`).
- **Semantics**: the annotation (parsed *lax*, `parse_entrypoint_annot_lax`)
  selects an entrypoint of the **current contract**; if absent, the default
  entrypoint is used. The typechecker resolves the entrypoint against the
  contract's own parameter type via `find_entrypoint`; the resulting type `ty` is
  the entrypoint's argument type. At runtime, pushes the typed contract value
  `Typed_originated {arg_ty; contract_hash = sc.self; entrypoint}`
  (`script_interpreter.ml:1373-1378`).
- **Errors**: typechecking fails if the entrypoint does not exist on the current
  contract, or with `Forbidden_instr_in_context` if `SELF` appears inside a
  **lambda**, in pushed `Data`, or inside a **view** (`script_ir_translator.ml:4468-4477`).
  See [§6](./06-errors.md).
- **Gas**: `cost_N_ISelf` (`michelson_v1_gas.ml:463`).
- **Notes**: The entrypoint annotation is parsed *lax* (an empty/`default`
  annotation is allowed), unlike `CONTRACT` which is *strict*.

### `SELF_ADDRESS`

- **Syntax**: `SELF_ADDRESS`
- **Typing**: `S ⟶ address : S` (`script_ir_translator.ml:4494`)
- **Semantics**: pushes the address `{destination = Contract (Originated sc.self);
  entrypoint = default}` (`script_interpreter.ml:1379-1382`). Always uses the
  default entrypoint; allowed inside views (unlike `SELF`).
- **Gas**: `cost_N_ISelf_address` (`michelson_v1_gas.ml:465`).

### `SENDER`

- **Syntax**: `SENDER`
- **Typing**: `S ⟶ address : S` (`script_ir_translator.ml:4460`)
- **Semantics**: pushes `{destination = sc.sender; entrypoint = default}`
  (`script_interpreter.ml:1369-1372`). `sc.sender` is the **immediate caller**:
  for a top-level transaction it is the source account; for an internal call it
  is the contract (or other destination) that emitted the internal operation.
  Note it is a `Destination.t`, so `SENDER` can be a non-implicit destination
  (e.g. an originated contract or a smart rollup).
- **Gas**: `cost_N_ISender` (`michelson_v1_gas.ml:461`).

### `SOURCE`

- **Syntax**: `SOURCE`
- **Typing**: `S ⟶ address : S` (`script_ir_translator.ml:4455`)
- **Semantics**: pushes `{destination = Contract (Implicit sc.payer);
  entrypoint = default}` (`script_interpreter.ml:1365-1368`). `sc.payer` is the
  **implicit account that signed and pays for the whole operation**; it is
  constant across the entire chain of internal operations triggered by that
  manager operation.
- **Gas**: `cost_N_ISource` (`michelson_v1_gas.ml:459`).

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
- **Gas**: `cost_N_IAddress` (`michelson_v1_gas.ml:432`).

### `CONTRACT ty`

- **Syntax**: `CONTRACT ty` or `CONTRACT %entrypoint ty`
- **Typing**: `address : S ⟶ option (contract ty) : S`
  (`script_ir_translator.ml:4259-4268`). `ty` must be a **passable** type
  (`parse_passable_ty`).
- **Semantics** (`script_interpreter.ml:1219-1241`):
  1. **Entrypoint reconciliation.** Let `addr.entrypoint` be the entrypoint of the
     input address and `instr.entrypoint` be the annotation on the instruction
     (parsed *strict*, `parse_entrypoint_annot_strict`, default if absent). The
     effective entrypoint is chosen as:
     - if `addr.entrypoint` is `default` → use `instr.entrypoint`;
     - else if `instr.entrypoint` is `default` → use `addr.entrypoint`;
     - else (both non-default) → result is **`None`** immediately.
  2. **Resolution and type-check.** With the effective entrypoint, calls
     `Script_ir_translator.parse_contract_for_script` against `addr.destination`
     and `ty`. This yields `Some contract` when the destination exists and its
     entrypoint's parameter type is compatible with `ty`, and `None` otherwise
     (e.g. the destination does not exist, the entrypoint does not exist, or the
     types do not match).
- **`None` conditions (exact):** both the address entrypoint and the instruction
  entrypoint are non-default and differ; **or** `parse_contract_for_script`
  fails to find a matching, well-typed contract/entrypoint. Otherwise `Some`.
- **Errors**: `CONTRACT` itself does not fail at runtime on a missing/ill-typed
  contract — it returns `None`. Type errors on `ty` are reported at typechecking.
  See [§6](./06-errors.md).
- **Gas**: `cost_N_IContract` (`michelson_v1_gas.ml:434`) plus the gas consumed by
  `parse_contract_for_script`.
- **Notes**: the instruction's entrypoint annotation is parsed *strict*.

### `IMPLICIT_ACCOUNT`

- **Syntax**: `IMPLICIT_ACCOUNT`
- **Typing**: `key_hash : S ⟶ contract unit : S` (`script_ir_translator.ml:4308`)
- **Semantics**: pushes a typed contract value `Typed_implicit key` for the
  implicit account of the given key hash (`script_interpreter.ml:1249-1254`). The
  account need not exist yet; transferring to it allocates it.
- **Gas**: `cost_N_IImplicit_account` (`michelson_v1_gas.ml:438`).

### `IS_IMPLICIT_ACCOUNT`

- **Syntax**: `IS_IMPLICIT_ACCOUNT`
- **Typing**: `address : S ⟶ option key_hash : S` (`script_ir_translator.ml:4313-4317`)
- **Semantics** (`script_interpreter.ml:1255-1264`): inspects `address.destination`.
  If it is `Contract (Implicit pkh)`, pushes `Some pkh`; for any other
  destination (originated contract, smart rollup, ZK rollup, …) pushes `None`.
  The address's entrypoint is ignored.
- **Errors**: none beyond gas.
- **Gas**: `cost_N_IIs_implicit_account` (`michelson_v1_gas.ml:440`).
- **Notes**: **Confirmed present and active** in protocol `alpha`. Primitive
  registered as `IS_IMPLICIT_ACCOUNT` (`michelson_v1_primitives.ml:75,293,458`).
  No feature flag gates it.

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
  payload `param` (`script_interpreter.ml:1242-1248`, via `transfer`). The
  produced operation's *sender* is the current contract (`sc.self`). The lazy
  storage diff of the parameter is computed and attached. Details in §8.
- **Errors**: forbidden inside a view (`check_not_in_view`,
  `script_ir_translator.ml:4293`). Runtime failures (e.g. balance) occur when the
  operation is *applied*, not when it is pushed. See [§6](./06-errors.md).
- **Gas**: `cost_N_ITransfer_tokens` (`michelson_v1_gas.ml:436`) plus serialization
  costs computed in `transfer`.

### `SET_DELEGATE`

- **Syntax**: `SET_DELEGATE`
- **Typing**: `option key_hash : S ⟶ operation : S` (`script_ir_translator.ml:4299-4305`)
- **Semantics**: builds an internal `Delegation` operation
  (`script_interpreter.ml:1306-1325`). `Some kh` sets the current contract's
  delegate to the corresponding implicit account; `None` removes the delegate.
  The operation's sender is `Contract (Originated sc.self)`. A fresh internal
  nonce is allocated.
- **Errors**: forbidden inside a view (`check_not_in_view`). Delegation validity
  is checked at application time. See [§6](./06-errors.md).
- **Gas**: `cost_N_ISet_delegate` (`michelson_v1_gas.ml:451`).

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
    newly originated contract** as `{destination = Contract (Originated h);
    entrypoint = default}`.
  The originated address is determined deterministically from the origination
  nonce (see §8).
- **Errors**: forbidden inside a view (`check_not_in_view`,
  `script_ir_translator.ml:4337`). Ill-typed/ill-formed inline scripts fail at
  typechecking (`Ill_typed_contract`, `Ill_formed_type`). See [§6](./06-errors.md).
- **Gas**: `cost_N_ICreate_contract` (`michelson_v1_gas.ml:449`) plus the cost of
  parsing/typechecking the inline script.
- **Notes**: the legacy `manager`/`spendable`/`delegatable` arguments were removed
  (`script_interpreter.ml:1291`); only the script argument remains.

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
  (`check_packable ~allow_contract:false` in the no-type form, or
  `parse_packable_ty` then `check_item_ty` in the explicit form). The `%tag`
  annotation is parsed *strict* (`parse_entrypoint_annot_strict`).
- **Semantics**: pushes an internal "event" operation carrying the payload value
  and its (unparsed) type and tag (`script_interpreter.ml:1702-1713`, via
  `emit_event`). Events have no contract recipient; they are recorded in the
  operation result for off-chain consumers. Full event semantics in
  [§8](./08-protocol-features.md).
- **Errors**: non-packable payload type rejected at typechecking. See [§6](./06-errors.md).
- **Gas**: `cost_N_IEmit` (`michelson_v1_gas.ml:663`) plus the cost of stripping
  the unparsed type.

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
  (`script_interpreter.ml:1279-1289`, via `iview`). On success pushes `Some
  result`; pushes `None` when the call cannot be performed:
  - the destination contract does not exist or has no view of that name;
  - the input type does not match the view's declared input type;
  - the declared output type of the view does not match `ty`;
  - the view's own execution fails (e.g. it itself raises), or recursion-depth
    limits are reached.
  A view runs in a restricted typing context (no operation-producing or stateful
  instructions); see [§8](./08-protocol-features.md) for the precise read-only
  rules and the propagated `step_constants` (the calling contract becomes the
  view's `SENDER`).
- **Gas**: `cost_N_IView` (`michelson_v1_gas.ml:305`) plus the gas consumed by the
  view's body.

---

## 5. Tickets

Ticket *amounts* are strictly positive naturals: a ticket amount is a
`Ticket_amount.t = n num` with the invariant **amount > 0**
(`ticket_amount.ml:28-31`: `of_n` returns `Some` only when `n > 0`). This
invariant drives the `None`/failure conditions below. The deep ticket model
(ownership transfer, balances, the ticket table) is in
[§8](./08-protocol-features.md).

### `TICKET`

- **Syntax**: `TICKET`
- **Typing**: `a : nat : S ⟶ option (ticket a) : S` (`script_ir_translator.ml:4610-4617`).
  `a` must be a **comparable** type (`check_comparable`).
- **Semantics** (`script_interpreter.ml:1630-1637`): pops the contents `a` and the
  amount `nat`. If the amount is `> 0`, pushes `Some {ticketer = Originated
  sc.self; contents; amount}`. If the amount is **`0`**, pushes **`None`**.
- **Gas**: `cost_N_ITicket` (`michelson_v1_gas.ml:473`).
- **Notes**: the ticketer is always the current contract (`sc.self`).

### `TICKET_DEPRECATED`

- **Syntax**: `TICKET_DEPRECATED`
- **Typing**: `a : nat : S ⟶ ticket a : S` (note: **not** wrapped in `option`)
  (`script_ir_translator.ml:4618-4629`). Only accepted in **legacy** mode;
  otherwise fails at typechecking with `Deprecated_instruction
  I_TICKET_DEPRECATED`. `a` must be comparable.
- **Semantics** (`script_interpreter.ml:1622-1629`): pops contents and amount. If
  amount `> 0`, pushes the ticket directly. If amount is **`0`**, it **fails** at
  runtime with `Forbidden_zero_ticket_quantity` (it does not return an option).
- **Errors**: `Forbidden_zero_ticket_quantity` on zero amount;
  `Deprecated_instruction` if used outside legacy mode. See [§6](./06-errors.md).
- **Gas**: `cost_N_ITicket` (same entry as `TICKET`).
- **Notes**: superseded by `TICKET`; kept only for legacy script parsing.

### `READ_TICKET`

- **Syntax**: `READ_TICKET`
- **Typing**: `ticket a : S ⟶ pair address (pair a nat) : ticket a : S`
  (`script_ir_translator.ml:4630-4639`). The output triple type is
  `opened_ticket_type = comparable_pair_3 address a nat`, i.e.
  `pair address a nat` right-nested as `pair address (pair a nat)`
  (`script_ir_translator.ml:1460`). The **original ticket is left on the stack**
  (it is duplicated, not consumed).
- **Semantics** (`script_interpreter.ml:1638-1646`): pushes
  `(addr, (contents, amount))` where `addr` is the ticketer's address (default
  entrypoint) and `amount` is the ticket's positive amount coerced to `nat`. The
  ticket itself stays underneath.
- **Gas**: `cost_N_IRead_ticket` (`michelson_v1_gas.ml:475`).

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
- **Gas**: `cost_N_ISplit_ticket` (`michelson_v1_gas.ml:481`).

### `JOIN_TICKETS`

- **Syntax**: `JOIN_TICKETS`
- **Typing**: `pair (ticket a) (ticket a) : S ⟶ option (ticket a) : S`
  (`script_ir_translator.ml:4651-4668`). Both tickets must have the same contents
  type.
- **Semantics** (`script_interpreter.ml:1665-1685`): pushes `Some` of a single
  ticket with summed amount **iff** the two tickets have the **same ticketer**
  *and* **equal contents** (compared with `compare_comparable`). Otherwise pushes
  **`None`**. The summed amount is always `> 0` since each input amount is `> 0`.
- **Gas**: `cost_N_IJoin_tickets`.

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
- **Gas**: `cost_N_ISapling_empty_state` (`michelson_v1_gas.ml:408`).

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
  against the state with anti-replay string `b58check(self) ^ b58check(chain_id)`.
  On success pushes `Some (bound_data, (balance, new_state))`; on verification
  failure pushes `None`.
- **Legacy/deprecated form**: when the top is a
  `sapling_transaction_deprecated` and the script is in **legacy** mode, the
  result type is instead `option (pair int (sapling_state ms))` (no `bytes`
  field), handled by `ISapling_verify_update_deprecated`
  (`script_ir_translator.ml:3547-3565`, `script_interpreter.ml:1452-1468`).
  Outside legacy mode the deprecated transaction type is rejected with
  `Deprecated_instruction T_sapling_transaction_deprecated`.
- **Gas**: `cost_N_ISapling_verify_update_with_blake2b` (`michelson_v1_gas.ml:402-406`).

---

## 7. Address registry

The address registry is a protocol table mapping `Destination.t` values to a
dense, monotonically-increasing natural index, exposed through two instructions
implemented in `script_address_registry.ml`. **Both are present and active in
protocol `alpha`** (primitives registered at
`michelson_v1_primitives.ml:164-165,382-383,547-548`); the typechecker accepts
them unconditionally (`script_ir_translator.ml:4318-4332`) — there is **no
feature flag** gating them at the Michelson level.

The underlying counter is non-negative by construction; if the protocol ever
returned a negative counter both instructions fail with
`Address_registry_invalid_counter` (`script_address_registry.ml:8-20`), a
"should-never-happen" guard.

### `INDEX_ADDRESS`

- **Syntax**: `INDEX_ADDRESS`
- **Typing**: `address : S ⟶ nat : S` (`script_ir_translator.ml:4318-4326`;
  IR node `IIndex_address : address → n num`, `script_typed_ir.ml:904-906`).
- **Semantics** (`script_interpreter.ml:1265-1271`, `script_address_registry.ml:22-41`):
  looks up `address.destination` in the registry, **inserting it if missing**
  (`Address_registry.add_if_missing`), and pushes its index as a `nat`. If the
  address was newly added, a registry diff is recorded (`register_diff`) so the
  insertion is part of the operation's effects. This instruction is **stateful**
  (it can mutate the registry), and the index returned is stable across calls
  for a given destination. The address's entrypoint is ignored (only
  `destination` is used).
- **Errors**: `Address_registry_invalid_counter` (theoretical). Forbidden inside
  a **view** (`check_not_in_view`, `script_ir_translator.ml:4320-4322`), because
  it is stateful and views must be read-only. See [§6](./06-errors.md).
- **Gas**: `cost_N_IIndex_address` (`michelson_v1_gas.ml:442`), accounted via
  `use_gas_counter_in_context`.

### `GET_ADDRESS_INDEX`

- **Syntax**: `GET_ADDRESS_INDEX`
- **Typing**: `address : S ⟶ option nat : S` (`script_ir_translator.ml:4327-4332`;
  IR node `IGet_address_index : address → n num option`,
  `script_typed_ir.ml:907-909`).
- **Semantics** (`script_interpreter.ml:1272-1278`, `script_address_registry.ml:43-57`):
  a **read-only** lookup of `address.destination` in the registry. Pushes `Some
  index` if the destination is already registered, and **`None`** if it has never
  been indexed. It does **not** insert the address (contrast `INDEX_ADDRESS`).
  The address's entrypoint is ignored.
- **Errors**: `Address_registry_invalid_counter` (theoretical). **Allowed inside
  views** (no `check_not_in_view` — it is read-only). See [§6](./06-errors.md).
- **Gas**: `cost_N_IGet_address_index` (`michelson_v1_gas.ml:447`), accounted via
  `use_gas_counter_in_context`.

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
