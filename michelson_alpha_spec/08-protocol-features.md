# Protocol-Integrated, Contract-Observable Features

*Pinned to Tezos protocol `alpha` at commit `fce8dfcf14b7815dad19f87adc036f20dd2966ca`
(protocol hash `ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment
version `17`). See [`README.md`](./README.md) for scope and conventions.*

This document describes the features where Michelson is **integrated with the
surrounding Layer-1 protocol**: big maps / lazy storage, tickets, global
constants, on-chain views, SAPLING, events, and the internal operations a
contract may emit. For each feature it describes only what is **observable from
a Michelson contract** (its inputs, its result on the stack, and what the
protocol does with the result insofar as a contract can detect it).

All source citations are `path:line`, relative to `src/proto_alpha/lib_protocol`
unless given as an absolute path. Cross-links: type properties live in
[`§3`](./03-type-system.md); per-instruction typing/semantics in
[`§4`](./04a-instructions-stack-control.md); gas in [`§5`](./05-gas-model.md); errors in
[`§6`](./06-errors.md); limits in [`§7`](./07-limits.md).

---

## 1. Big maps / lazy storage

A `big_map k v` is a persistent key/value map that is **not** loaded eagerly:
only a numeric identifier is stored on chain, and individual keys are read from
storage on demand during execution. At the end of a successful execution the
protocol emits a compact **lazy-storage diff** instead of re-serializing the
whole map (`lazy_storage_kind.mli:26-40`).

`big_map` is one of two **lazy storage kinds**; the other is `sapling_state`
(§5). They share the same identity, diff and copy machinery
(`lazy_storage_kind.mli:129-136`).

### 1.1 The `big_map` type and where it may appear

`big_map` is a two-argument type whose key must be **comparable** and whose
value must satisfy the *big-map value* property (no nested `big_map`, no
`operation`); see [`§3`](./03-type-system.md). It is parsed by
`parse_big_map_ty` (`script_ir_translator.ml:990-1007`) and the value type by
`parse_big_map_value_ty`.

A `big_map` (like `sapling_state`) is **lazy storage** and may only appear where
`allow_lazy_storage` is set — i.e. at the **root of the parameter and storage
types**, in positions reachable without crossing another lazy-storage or a
packable boundary. Anywhere else, parsing fails with `Unexpected_lazy_storage`
(`script_ir_translator.ml:870-876`, `script_ir_translator.ml:1078`). In
particular a `big_map` is **not packable** — `PACK`/`UNPACK` and `EMIT` reject
it (`script_ir_translator.ml:1078` `check_packable` raises
`Unexpected_lazy_storage`), which prevents stealing a lazy-storage id via
`PUSH t id` or `UNPACK`.

A `big_map` **is** dupable, provided its value type is dupable
(`script_ir_translator.ml:250-252`); the duplication is logical — see
copy-on-write (§1.4).

### 1.2 Big-map identity

Big-map ids are arbitrary-precision integers (`Z.t`)
(`lazy_storage_kind.ml:91-127`). Two id ranges exist:

- **Permanent** ids are **non-negative** and allocated by an on-chain counter
  starting at `0` and incremented by `Z.succ`
  (`lazy_storage_kind.ml:106-112`, `init = Z.zero`, `next = Z.succ`). These are
  the ids a contract can observe in its persisted storage.
- **Temporary** ids are **strictly negative**, starting at `-1` and decremented
  by one (`lazy_storage_kind.ml:118` `is_temp z = z < 0`,
  `lazy_storage_kind.ml:129-137` `Temp_id.init = -1`, `next = Z.sub z Z.one`).
  Temporary ids are used for big maps that are only passed between contracts
  within one operation and never persisted; they are cleaned up at the end of
  the operation (`lazy_storage_diff.mli:53`).

Fresh ids are obtained from `Lazy_storage_diff.fresh ~temporary`
(`lazy_storage_diff.mli:40-44`): `temporary:true` draws a negative id from the
in-context temp counter, `temporary:false` draws the next non-negative id.

A big-map literal in storage/parameter data is either a bare integer id, a
sequence of `Elt` items (an in-memory map with no id yet), or a
`Pair <id> { ... }` (an existing id with an overlay of updates)
(`script_ir_translator.ml:2446-2473`). Supplying an explicit id is only
accepted when `allow_forged_lazy_storage_id` is set (i.e. when parsing a
contract's own persisted storage), and the id must already exist with a
matching key/value type, otherwise `Invalid_big_map`
(`script_ir_translator.ml:2478-2507`). User-supplied parameters cannot name an
arbitrary id.

### 1.3 Operations on big maps

In memory, a big map carries an optional id, a key-hashed **overlay** of
pending changes (`diff`), and its key/value types
(`script_big_map.ml:32-39`). Keys are addressed by their `Script_expr_hash`
computed from the comparable key (`hash_comparable_data`).

| Instruction | Observable behaviour |
|-------------|----------------------|
| `EMPTY_BIG_MAP k v` | Pushes a fresh empty big map with no id (`script_big_map.ml:32-39`, `script_ir_translator.ml:3488-3500`). |
| `MEM` | `true` iff the key is present: checks the overlay first, then the on-chain id (`script_big_map.ml:41-50`). A key whose overlay entry is a removal (`None`) reads as absent. |
| `GET` | Pushes `option v`: overlay hit returns the overlay value (possibly `None`); overlay miss with an id reads from storage and parses the value lazily (`script_big_map.ml:52-76`). |
| `UPDATE` | Sets `Some v` (insert/overwrite) or `None` (remove) for the key in the overlay; returns the updated big map (`script_big_map.ml:78-94`). |
| `GET_AND_UPDATE` | Returns the previous value (`option v`) **and** the updated big map; the read uses the pre-update state (`script_big_map.ml:96-101`). |

Reads are charged gas (key hashing, storage access, value parsing); see
[`§5`](./05-gas-model.md). All writes accumulate in the in-memory overlay and
are flushed as a diff only at the end of execution (§1.4).

### 1.4 The lazy-storage diff and copy-on-write

When execution finishes, each big map reachable from the result is converted to
a diff item (`diff_of_big_map`, `script_ir_translator.ml:5621-5675`). A diff
item is `(kind, id, diff)` where `diff` is one of
(`lazy_storage_diff.mli:14-29`):

- `Remove` — the big map is dropped.
- `Update {init; updates}` where `init` is:
  - `Existing` — reuse the id, applying only the `updates` (the common case for
    a contract's own storage map).
  - `Copy {src}` — allocate a **new** id and logically copy the contents of
    `src`, then apply `updates`. This is the **copy-on-write** step: when the
    same source id appears more than once in the result (because the map was
    `DUP`ed and both copies survive), every occurrence after the first gets a
    fresh id via `Copy` (`script_ir_translator.ml:5624-5639`). The first
    occurrence reuses the id so the originator is only charged for the diff.
  - `Alloc {key_type; value_type}` — a brand-new map (had no id) gets a fresh
    id and its key/value types recorded (`script_ir_translator.ml:5640-5648`).

`updates` is the list of per-key changes, each `{key; key_hash; value}` with
`value = None` meaning removal (`lazy_storage_kind.mli:92-104`). The `key` is
not used to apply the update (only `key_hash` is) but is included so it is
visible in the receipt (`lazy_storage_kind.mli:94-95`).

The diff is applied to storage by `Lazy_storage_diff.apply`, which returns the
storage-size delta the contract pays for (`lazy_storage_diff.mli:35-38`).
Temporary (negative-id) big maps produce diffs that are discarded at operation
end (`lazy_storage_diff.mli:53`).

A contract observes lazy storage as: its storage map keeps the same id across
calls (so other contracts can read it by id only if it leaks), `DUP` followed
by independent mutation of both copies yields **two independent maps** (distinct
ids in the resulting storage / transferred parameters), and big maps cannot be
`PACK`ed.

---

## 2. Tickets

A `ticket cty` is a non-forgeable, non-duplicable value representing an amount
of an abstract asset minted by a specific contract.

### 2.1 Value structure and type

A ticket value is a record `{ticketer; contents; amount}`
(`script_typed_ir.ml:218-220`):

- `ticketer : Contract.t` — the address that minted it (always the minter, set
  by the protocol, never chosen by the contents).
- `contents : 'a` — a value of the **comparable** content type `cty`.
- `amount : Ticket_amount.t` — a **strictly positive** natural number.

The type `ticket cty` requires `cty` comparable (`script_typed_ir.ml:1362`,
`ticket_t`, `script_typed_ir.ml:2087-2090`). Ticket amounts are represented by
`Ticket_amount.t`, a `private nat` that is **always > 0**: `of_n`/`of_z` return
`None` for zero or negative inputs, `sub` returns `None` when the result would
be non-positive, `add` is plain addition, `one` is the smallest amount
(`ticket_amount.mli:28-49`, `ticket_amount.ml:30-43`). There is no explicit
upper bound on the amount in the type; it is a `nat` (unbounded).

### 2.2 Non-duplicability

`ticket` types are **not dupable**: `check_dupable_ty` rejects any `Ticket_t`
with `Unexpected_ticket` (`script_ir_translator.ml:225`). They are also **not
packable** (`check_packable` rejects `Ticket_t` with `Unexpected_ticket`,
`script_ir_translator.ml:1096`). Consequently a contract cannot `DUP` a ticket
or smuggle one through `PACK`/`UNPACK`. Tickets **may** be stored and
transferred; ownership is tracked by the protocol's ticket table (see §2.5).

### 2.3 Ticket instructions

| Instruction | Stack effect | Observable semantics |
|-------------|--------------|----------------------|
| `TICKET` | `cty : nat : S` → `option (ticket cty) : S` | Mints a ticket with `ticketer = SELF`, the given contents and amount. If amount is `0`, pushes `None`; otherwise `Some ticket` (`script_interpreter.ml:1630-1637`). Requires `cty` comparable (`script_ir_translator.ml:4610-4617`). |
| `TICKET_DEPRECATED` | `cty : nat : S` → `ticket cty : S` | Legacy form: mints unconditionally but **fails** with `Forbidden_zero_ticket_quantity` if amount is `0` (`script_interpreter.ml:1622-1629`). Only typeable in `legacy` mode (`script_ir_translator.ml:4618-4629`). |
| `READ_TICKET` | `ticket cty : S` → `pair address (pair cty nat) : ticket cty : S` | Reads the ticket non-destructively: pushes `(ticketer-as-address, (contents, amount))` and leaves the ticket. The address has the default entrypoint and destination = the ticketer (`script_interpreter.ml:1638-1646`). Result type is `opened_ticket_type` = `pair address cty nat` (`script_ir_translator.ml:1460`, `script_ir_translator.ml:4630-4639`). |
| `SPLIT_TICKET` | `ticket cty : pair nat nat : S` → `option (pair (ticket cty) (ticket cty)) : S` | Splits one ticket into two with the given amounts. Pushes `None` unless **both** amounts are `> 0` **and** their sum equals the original amount; on success the two tickets share `ticketer` and `contents` (`script_interpreter.ml:1647-1664`). |
| `JOIN_TICKETS` | `pair (ticket cty) (ticket cty) : S` → `option (ticket cty) : S` | Merges two tickets. Pushes `Some` (with summed amounts) iff the two `ticketer`s are equal **and** the two `contents` are equal (by `compare_comparable`); otherwise `None` (`script_interpreter.ml:1665-1685`). The content types are required equal at type-check time (`script_ir_translator.ml:4651-4668`). |

`SPLIT_TICKET`/`JOIN_TICKETS` together preserve the total amount: the split
checks `amount_a + amount_b = amount` exactly, and the join sums the two
amounts.

### 2.4 Ticket amount bounds

The only bound enforced at the value level is **positivity**: minting or
splitting to a zero amount yields `None` (or the deprecated failure), and a join
can only increase amounts. The amount type is an unbounded `nat`.

### 2.5 Ticket accounting (observable via storage / operations)

After a successful execution the protocol computes a **ticket diff** describing
the change in ticket balances owned by the contract, by scanning the tickets
reachable from the argument, the old storage, the new storage and the
lazy-storage diff (`script_interpreter.ml:1920-1937`, via `Ticket_scanner` and
`Ticket_accounting.ticket_diffs`). A contract observes this only **indirectly**:
a ticket it stores remains owned by it; a ticket sent out in a
`TRANSFER_TOKENS` parameter (or to an implicit account) leaves its balance;
attempting to spend more of a ticket than it owns makes the operation fail. The
exact balance ledger (`ticket_balance_key.ml`, `ticket_storage.ml`) is not
directly readable from a contract.

**Confirmed:** there are two distinct mechanisms. (1) A *storage/accounting*
underflow — a ticket-balance update that would drive an owner's balance below
zero — fails with `Negative_ticket_balance {key; balance}` (id
`Negative_ticket_balance`, `ticket_storage.ml:27`, raised at `:68`-`72` via
`fail_when (balance < 0)`) during ticket-diff application, outside the
interpreter. (2) Purely *arithmetic* ticket failures inside the interpreter do
**not** raise this error: `SPLIT_TICKET` returns `None` (so the instruction
yields `None` on its option result) when the two requested parts do not sum
*exactly* to the original amount (`script_interpreter.ml:1647`-`1663`), and
`JOIN_TICKETS` likewise yields `None` on mismatch. These option results are
ordinary values, not protocol errors.

---

## 3. Global constants

A **global constant** is a Micheline expression registered on chain and
referenced from scripts by its `Script_expr_hash`. References are written with
the `constant` primitive (`H_constant`), whose single argument is a string
holding the base58check hash of the target expression.

### 3.1 Expansion at parse time, purely syntactic

Before type-checking, the whole script (code and toplevel) is **expanded**:
every `constant "<hash>"` node is replaced by the registered Micheline
expression for that hash (`Global_constants_storage.expand`,
`global_constants_storage.ml:169-238`). Expansion is performed by
`script_ir_translator.ml` at the relevant parse entry points
(`script_ir_translator.ml:5206`, `:5375`, `:6110`, `:6119`).

Expansion is **purely syntactic and recursive**: it is a bottom-up
Micheline-tree fold that does not look at Michelson types
(`global_constants_storage.ml:39-58`, `:185-225`). A `constant` node must have
exactly one `String` argument and no annotations, else
`Badly_formed_constant_expression` (`global_constants_storage.ml:196-223`). The
hash must resolve to a registered expression, else `Nonexistent_global`
(`global_constants_storage.ml:140-145`). Expansion is memoized per operation, so
the same constant referenced many times is fetched once
(`global_constants_storage.ml:203-221`). After expansion the result is fed to
the ordinary type-checker; constants are therefore **not** a runtime feature and
are invisible after parsing.

### 3.2 Limits

Expansion is bounded (see [`§7`](./07-limits.md)):

- The fully expanded expression must not exceed the Micheline node-count and
  byte limits, else `Expression_too_large`
  (`global_constants_storage.ml:160-167`, `:227-232`; uses
  `Constants_repr.max_micheline_node_count` and
  `max_micheline_bytes_limit`).
- At **registration** time, the expanded expression's nesting depth must not
  exceed `Constants_repr.max_allowed_global_constant_depth`, else
  `Expression_too_deep` (`global_constants_storage.ml:243-261`, `:270-275`).

### 3.3 Registration

A constant is registered (outside Michelson execution, by a dedicated manager
operation) via `Global_constants_storage.register`
(`global_constants_storage.ml:263-281`): the expression is expanded (to check
size/depth), but the **unexpanded** form is what gets stored, keyed by the
`Script_expr_hash` of the original expression
(`expr_to_address_in_context`, `:147-158`). Re-registering an existing
expression fails with `Expression_already_registered`
(`global_constants_storage.ml:278`).

---

## 4. On-chain views

A **view** is a named, read-only function declared at a contract's toplevel that
another contract can call with the `VIEW` instruction to read computed data
without producing any effect.

### 4.1 View declarations

Views are toplevel `view` primitives, each with four arguments: a **name**
(string), an **input type**, an **output type**, and **code**
(`script_ir_translator.ml:2012-2030`, `K_view`). A `view` with the wrong arity
fails with `Invalid_arity` (`script_ir_translator.ml:2029-2030`).

The name must be a `String` of **at most 31** characters drawn from
`[a-zA-Z0-9_.%@]`, else `View_name_too_long` / `Bad_view_name`
(`script_ir_translator.ml:1951-1973`). Duplicate view names in one contract
fail with `Duplicated_view_name` (`script_ir_translator.ml:2020`). A view's
code is type-checked against stack `input × storage → output`, where `storage`
is the host contract's storage type (`parse_view`,
`script_ir_translator.ml:2554-2603`).

### 4.2 The `VIEW` instruction

`VIEW name out_ty` has stack effect
`input : address : S` → `option out_ty : S`
(parsed at `script_ir_translator.ml`; executed by `iview`,
`script_interpreter.ml:453-635`).

Semantics: the `address` names the **target** contract; the instruction looks up
the named view there, runs it with the caller's `input` and the target's own
storage, and pushes `Some result` on success or `None` on any failure condition.

It is **read-only**: the called view runs with `amount = 0`, the target's own
`self`/`storage`/`balance`, and the original `payer/chain_id/now/level`
(`script_interpreter.ml:528-543`, `:610-629`). It cannot emit operations and
cannot change the target's storage — neither the lazy-storage diff nor the
operation list of the view's execution is committed. The caller observes only
the returned value.

`VIEW` pushes **`None`** (never fails the caller) in all of these cases
(`return_none`, `script_interpreter.ml:468-471`):

- the destination is not an originated contract (implicit account, rollup)
  (`script_interpreter.ml:473-475`);
- the target contract does not exist / has no script
  (`script_interpreter.ml:477-479`);
- the named view is absent (`script_interpreter.ml:562-563`);
- the view's input/output types do not match the instruction's `out_ty` and the
  pushed `input`'s type (`Inconsistent_types_fast` →
  `script_interpreter.ml:597-599`).

On success the result is wrapped with `ICons_some`, yielding `Some result`
(`script_interpreter.ml:600-635`). Gas is shared with the caller, so a view
call that exhausts gas fails the **whole** operation (it is not converted to
`None`).

---

## 5. SAPLING

SAPLING provides a shielded-pool primitive. A `sapling_state {ms}` is **lazy
storage** (like `big_map`, §1) holding a shielded pool with a fixed memo size
`ms`; a `sapling_transaction {ms}` is an opaque transaction blob to be verified
against a state.

### 5.1 Types

- `sapling_state {ms}` — `Sapling_state_t : Sapling.Memo_size.t -> ...`
  (`script_typed_ir.ml:1355`). It is lazy storage and shares §1's id/diff
  machinery (`lazy_storage_kind.mli:107-119`); its diff is a
  `Sapling_repr.diff` of new commitments/ciphertexts and nullifiers
  (`sapling_repr.ml:42-64`). Like `big_map`, it may appear only at lazy-storage
  positions and is **not packable** (`check_packable` rejects
  `Sapling_state_t`, `script_ir_translator.ml:1079`).
- `sapling_transaction {ms}` — `Sapling_transaction_t`
  (`script_typed_ir.ml:1351`). Packable but not comparable; dupable.
- `sapling_transaction_deprecated {ms}` — `Sapling_transaction_deprecated_t`
  (`script_typed_ir.ml:1353`), used only by the deprecated verify variant.

The **memo size** `ms` is a fixed non-negative integer
(`sapling_repr.ml:66-92`); the state and any transaction verified against it
must have matching memo sizes.

### 5.2 `SAPLING_EMPTY_STATE`

`SAPLING_EMPTY_STATE ms` pushes a fresh empty state with memo size `ms`
(stack: `S` → `sapling_state {ms} : S`)
(`script_ir_translator.ml:3539-3546`, `script_interpreter.ml:1428-1430`).

### 5.3 `SAPLING_VERIFY_UPDATE`

Stack effect:
`sapling_transaction {ms} : sapling_state {ms} : S`
→ `option (pair bytes (pair int (sapling_state {ms}))) : S`
(typed at `script_ir_translator.ml:3566-3578`; the state and transaction memo
sizes must be equal, else a memo-size error).

Semantics (`script_interpreter.ml:1431-1451`): the transaction is verified
against the current state using an **anti-replay** string equal to the host
contract's address concatenated with the chain id
(`address ^ chain_id`, `script_interpreter.ml:1434-1437`). The verification is
delegated to `Sapling.verify_update`; the state's stored roots/nullifiers
provide anti-replay protection. On success it pushes
`Some (bound_data, (balance, new_state))` where:

- `bound_data` is `bytes` carried by the transaction
  (`transaction.bound_data`),
- `balance` is the transaction's net balance as a signed `int`
  (`Script_int.of_int64 balance`),
- `new_state` is the **updated** `sapling_state` (with the transaction applied).

On verification failure it pushes `None`
(`script_interpreter.ml:1451`).

The **deprecated** variant `SAPLING_VERIFY_UPDATE` over
`sapling_transaction_deprecated` returns the older shape
`option (pair int (sapling_state {ms}))` — i.e. **without** the `bytes`
`bound_data` field (`script_ir_translator.ml:3547-3565`,
`script_interpreter.ml:1452-1468`). It is only typeable in `legacy` mode; in
non-legacy mode it fails with `Deprecated_instruction`.

The updated state surfaces as the contract's lazy storage at the end of
execution (§1.4), exactly as a `big_map` would.

---

## 6. Events (`EMIT`)

`EMIT %tag ty` lets a contract record a typed event in the operation receipt
without changing any state.

### 6.1 The instruction

`EMIT` comes in two forms (`script_ir_translator.ml:4674-4696`):

- `EMIT %tag` — the event type is inferred from the top stack element; that type
  must be **packable with no contract** (`check_packable ~allow_contract:false`,
  `script_ir_translator.ml:4676`).
- `EMIT %tag ty` — an explicit type, which must be packable
  (`parse_packable_ty`) and equal to the top stack element's type
  (`script_ir_translator.ml:4685-4690`).

Stack effect: `data : S` → `operation : S`. The `%tag` annotation is an
**entrypoint-style** annotation parsed by `parse_entrypoint_annot_strict`
(`script_ir_translator.ml:4677`, `:4690`); it defaults to the default
entrypoint when absent.

### 6.2 Observable result

`EMIT` produces an **internal operation** of kind `Event` carrying the unparsed
type, the tag, and the **packed payload** (the data unparsed in `Optimized`
mode) (`script_interpreter_defs.ml:597-619`; the op is
`Event {ty; tag; unparsed_data}`). Because only packable types are allowed, the
event carries no lazy storage (`lazy_storage_diff = None`,
`script_interpreter_defs.ml:603-604`).

Like all internal operations, the event is pushed as an `operation` value and
takes effect only if the emitting contract returns it in its operation list
(§7). An applied event yields an `Event` operation result in the receipt with
the type, tag and payload (`apply_internal_results.ml:47-52`, `:108`,
`:418-448`) and consumes gas only (`IEvent_result {consumed_gas}`,
`apply_internal_results.ml:180-183`). An event makes **no state change** and
emits no further operations.

---

## 7. Internal operations (`TRANSFER_TOKENS`, `CREATE_CONTRACT`, `SET_DELEGATE`)

These three instructions each push an `operation` value onto the stack. The
operation has **no effect by itself**: it is executed by the protocol only if
the contract returns it in the `list operation` that is the first component of
its result pair.

Each emitted operation is wrapped as an `Internal_operation {sender; operation;
nonce}` where `sender` is the emitting contract and `nonce` is a fresh internal
nonce assigned in execution order (`fresh_internal_nonce`,
e.g. `script_interpreter_defs.ml:716`, `:763`,
`script_interpreter.ml:1314`). The nonce/counter ordering is the order in which
the instructions execute.

### 7.1 `TRANSFER_TOKENS`

Stack: `param : mutez : contract 'p : S` → `operation : S`
(`script_interpreter.ml:1242-1248`, helper `transfer`
`script_interpreter_defs.ml:638-726`).

The emitted operation depends on the destination's `contract` value:

- **Implicit account**: `Transaction_to_implicit {destination; amount}`
  (parameter is `unit`) (`script_interpreter_defs.ml:644-646`); a special
  ticket-bearing form `Transaction_to_implicit_with_ticket` exists when the
  parameter is a ticket (`:647-661`).
- **Originated (smart) contract**: `Transaction_to_smart_contract` with
  `destination`, `amount`, `entrypoint`, the parameter value and its unparsed
  form; lazy storage in the parameter is extracted into a **temporary** diff so
  big maps/sapling states may be passed (`script_interpreter_defs.ml:662-692`).
- Rollup destinations produce the corresponding rollup transaction operations
  (`:693-714`) — out of scope here.

Observable contents: destination address, transferred `amount`, target
entrypoint and the parameter.

### 7.2 `CREATE_CONTRACT`

Stack: `option key_hash : mutez : 'storage : S` → `operation : address : S`
(`script_interpreter.ml:1290-1305`, helper `create_contract`
`script_interpreter_defs.ml:728-768`).

It builds an `Origination {credit; delegate; code; unparsed_storage;
preorigination; storage_type; storage}` operation
(`script_interpreter_defs.ml:751-762`): `credit` is debited from the creating
contract, `delegate` is the optional `key_hash`, `code` is the static script
argument of the instruction, and the initial storage is the popped value (its
lazy storage extracted into a temporary diff).

The instruction **immediately** pushes the **address** of the contract-to-be
(`{destination = Originated preorigination; entrypoint = default}`,
`script_interpreter.ml:1301-1304`) so the rest of the code can refer to it
before the origination is applied.

**Address derivation (observable):** the originated address is
`Contract_hash.of_nonce nonce` where `nonce` is the current **origination
nonce** = `{operation_hash; origination_index}` incremented for each origination
(`contract_repr.ml:169`, `contract_storage.ml:532-535`). The hash is the
Blake2b-based `KT1…` hash of the binary-encoded origination nonce
(`contract_hash.ml:45-51`, `origination_nonce.ml:28-43`). The origination index
starts at `0` for an operation and increases by one per `CREATE_CONTRACT`, so a
contract can predict the address it just created but the result also depends on
the enclosing operation hash, which it cannot read.

### 7.3 `SET_DELEGATE`

Stack: `option key_hash : S` → `operation : S`
(`script_interpreter.ml:1306-1325`). It emits a `Delegation delegate` internal
operation (`script_interpreter.ml:1312-1322`); `Some kh` sets the delegate to
`kh`, `None` removes the delegate. It carries no lazy storage
(`lazy_storage_diff = None`, `script_interpreter.ml:1323`).

### 7.4 Ordering and execution

Within one contract, operations are pushed onto the stack and consed into the
returned `list operation`; that list's order is the order the contract chooses
(typically the order of `CONS`). After the contract finishes, its returned list
becomes `ops.elements` (`script_interpreter.ml:1896-1898`) and is handed to the
protocol.

The protocol executes internal operations with a single **worklist**
(`apply_internal_operations`, `apply.ml:1688-1730`). Operations are taken from
the **front** of the worklist; when an operation is itself a contract call that
emits a new list `emitted`, that list is **prepended** to the remaining
worklist: `apply ctxt … (emitted @ rest)` (`apply.ml:1724-1728`). This makes
execution **depth-first**: a transaction's own sub-operations run before the
emitter's siblings, in the emitter's declared order. (Contrast with a BFS queue,
which would append.)

If any internal operation fails, all **subsequent** operations in the worklist
are marked `Skipped` and the whole operation is a `Failure`
(`apply.ml:1708-1723`). Replaying an internal nonce raises
`Internal_operation_replay` (`apply.ml:1696-1698`).

A contract therefore observes: (1) the operations it returns run **after** its
own code completes, (2) in the order of its returned list, (3) depth-first with
respect to nested calls, and (4) any failure downstream rolls back the entire
operation.

**Confirmed:** the `KT1` address pushed by `CREATE_CONTRACT` is the address the
contract will actually have. `create_contract` computes it via
`Contract.fresh_contract_from_current_nonce` (the `preorigination`,
`script_interpreter_defs.ml:748`-`749`), and the interpreter pushes
`Destination.Contract (Originated contract)` for that very `contract` onto the
stack in the **same** execution step (`script_interpreter.ml:1301`-`1304`),
*before* the deferred `Origination` internal operation runs. Application reuses
the same preorigination/nonce and performs no re-derivation, so the pushed
address and the originated address always coincide. If the origination is later
rolled back by a downstream failure, the whole operation fails — there is no
state in which the pushed address survives but names a different contract.
