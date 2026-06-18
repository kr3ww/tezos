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

Each requirement is stated in language-neutral terms — value domains, effects,
constraints, errors — so it can be reimplemented without reading any OCaml.
Parenthetical `path:line` pointers (relative to `src/proto_alpha/lib_protocol`
unless an absolute path is given) are **non-normative**: they let a reader
cross-check a claim against the pinned commit and may be skipped. Cross-links:
type properties live in
[`§3`](./03-type-system.md); per-instruction typing/semantics in
[`§4`](./04a-instructions-stack-control.md); gas in [`§5`](./05-gas-model.md); errors in
[`§6`](./06-errors.md); limits in [`§7`](./07-limits.md).

---

## 0. How a contract is stored in the context

An originated contract is identified by a `KT1…` address and is represented on
chain by two Micheline expressions:

- its **code** — the script (`parameter` / `storage` / `code` / `view` toplevel
  primitives, [§1](./01-overview.md)); and
- its current **storage value**.

Both are stored in the canonical Micheline binary form ([§2](./02-micheline.md)),
with values represented as described in
[§2b](./02b-value-representation.md). Loading them for a call costs gas (a
storage read plus deserialization), unless the contract is in the script cache,
in which case that cost is skipped ([§5](./05-gas-model.md)).

Two observable invariants govern this storage:

- **Code is immutable.** A contract's code is fixed at origination — by an
  origination operation or by another contract's `CREATE_CONTRACT` (§7.2) — and
  never changes afterwards. No instruction can modify the code of any contract,
  including the one executing. Because the code cannot change during a call, it
  is not re-serialized after a call.
- **Storage is mutable.** Each successful call replaces the contract's storage
  with the new storage value its `code` returns (the second component of the
  output pair, [§1](./01-overview.md)). That new value is re-serialized to
  canonical Micheline and its byte size measured; the size change drives
  storage-burn accounting, observable to the caller through balance updates.

Big maps reachable from the storage are not stored inline: they are kept as
separate **lazy storage** (§1) and the storage value holds only their integer
identifiers. The already-elaborated form of a contract's code and storage may be
retained in the contract cache, which affects only the gas of later calls
([§5](./05-gas-model.md)), never their results.

---

## 1. Big maps / lazy storage

A `big_map k v` is a persistent key/value map that is **not** loaded eagerly:
only a numeric identifier travels with the value, and individual keys are read
from storage on demand during execution. At the end of a successful execution
the protocol emits a compact **lazy-storage diff** — a record of the per-key
changes — instead of re-serializing the whole map
(`lazy_storage_kind.mli:26-40`).

`big_map` is one of two kinds of **lazy storage**; the other is `sapling_state`
(§5). Both behave identically with respect to identity, diffing and copying
(`lazy_storage_kind.mli:129-136`).

### 1.1 The `big_map` type and where it may appear

`big_map` is a two-argument type whose key must be **comparable** and whose
value must satisfy the *big-map value* property (no nested `big_map`, no
`operation`); see [`§3`](./03-type-system.md)
(`script_ir_translator.ml:990-1007`).

A `big_map` (like `sapling_state`) is **lazy storage** and may appear only at
the **root of the parameter and storage types**, in positions reachable without
crossing another lazy-storage value or a packable boundary. Anywhere else,
parsing fails with `Unexpected_lazy_storage`
(`script_ir_translator.ml:870-876`, `:1078`). In particular a `big_map` is
**not packable**: `PACK`/`UNPACK` and `EMIT` reject it with the same error
(`script_ir_translator.ml:1078`). This prevents a contract from fabricating or
stealing a lazy-storage id via `PUSH t id` or `UNPACK`.

A `big_map` **is** duplicable, provided its value type is duplicable
(`script_ir_translator.ml:250-252`); the duplication is logical — see
copy-on-write (§1.4).

### 1.2 Big-map identity

A big-map id is an **arbitrary-precision integer**
(`lazy_storage_kind.ml:91-127`). Two id ranges exist:

- **Permanent** ids are **non-negative**. They are handed out by an on-chain
  counter that starts at `0` and increases by one each time a permanent id is
  drawn (`lazy_storage_kind.ml:106-112`). These are the ids a contract can
  observe in its persisted storage.
- **Temporary** ids are **strictly negative**. They start at `-1` and decrease
  by one each time a temporary id is drawn (`lazy_storage_kind.ml:118`, `:129-137`).
  Temporary ids are used for big maps that are only passed between contracts
  within one operation and never persisted; they are discarded at the end of
  the operation (`lazy_storage_diff.mli:53`).

A fresh id is drawn either as a permanent (non-negative) id from the global
counter or as a temporary (negative) id from the per-operation counter, as
required (`lazy_storage_diff.mli:40-44`).

In serialized data, a big map is written as one of three forms
(`script_ir_translator.ml:2446-2473`):

- a bare integer id;
- a sequence of `Elt key value` items — an in-memory map with **no** id yet;
- `Pair <id> { Elt … }` — an existing id together with an overlay of pending
  updates.

A form that names an explicit id is accepted **only** when parsing a contract's
own persisted storage, and only if that id already exists with a matching
key/value type; otherwise parsing fails with `Invalid_big_map`
(`script_ir_translator.ml:2478-2507`). A caller-supplied parameter can therefore
**never** name an arbitrary existing id.

### 1.3 Operations on big maps

Conceptually, while loaded a big map is an optional id plus an **overlay** of
pending changes keyed by the hash of the (comparable) key. The overlay records,
per key, either a new value or a removal, and takes precedence over whatever is
in storage. The instructions observe it as follows:

| Instruction | Observable behaviour |
|-------------|----------------------|
| `EMPTY_BIG_MAP k v` | Pushes a fresh empty big map with no id (`script_big_map.ml:32-39`, `script_ir_translator.ml:3488-3500`). |
| `MEM` | `true` iff the key is present: the overlay is consulted first, then storage via the id (`script_big_map.ml:41-50`). A key the overlay marks as removed reads as absent. |
| `GET` | Pushes `option v`: an overlay hit returns the overlay value (which may itself be "removed", i.e. `None`); an overlay miss with an id reads and parses the value from storage on demand (`script_big_map.ml:52-76`). |
| `UPDATE` | Records `Some v` (insert/overwrite) or `None` (remove) for the key in the overlay; returns the updated big map (`script_big_map.ml:78-94`). |
| `GET_AND_UPDATE` | Returns the previous value (`option v`) **and** the updated big map; the returned value reflects the state **before** the update (`script_big_map.ml:96-101`). |

Reads are charged gas (key hashing, storage access, value parsing); see
[`§5`](./05-gas-model.md). All writes accumulate in the overlay and are flushed
as a diff only at the end of execution (§1.4).

### 1.4 The lazy-storage diff and copy-on-write

When execution finishes, each big map reachable from the result is turned into a
**diff item** carrying the id and the change to apply
(`script_ir_translator.ml:5621-5675`). The change is one of
(`lazy_storage_diff.mli:14-29`):

- **Remove** — the big map is dropped.
- **Update**, applying a list of per-key updates against an existing id (the
  common case for a contract's own storage map).
- **Copy** — allocate a **new** id, logically copy the contents of a source id,
  then apply the per-key updates. This is the **copy-on-write** step: when the
  same source id appears more than once in the result (because the map was
  `DUP`ed and both copies survive), the first occurrence reuses the id and every
  later occurrence gets a fresh id by copying (`script_ir_translator.ml:5624-5639`).
  Reusing the id for the first occurrence means the originator is charged only
  for the diff, not for a full copy.
- **Alloc** — a brand-new map (one that had no id) gets a fresh id and has its
  key and value types recorded (`script_ir_translator.ml:5640-5648`).

Each per-key update is `(key, key_hash, value)`, where `value` absent means
removal. The update is applied using the **key hash**; the plain key is carried
only so it appears in the operation receipt (`lazy_storage_kind.mli:92-104`).

Applying the diff to storage yields the storage-size delta the contract pays for
(`lazy_storage_diff.mli:35-38`). Diffs for temporary (negative-id) big maps are
discarded at operation end (`lazy_storage_diff.mli:53`).

A contract therefore observes lazy storage as follows: its storage map keeps the
**same id** across calls (so another contract can read it by id only if that id
leaks); a `DUP` followed by independent mutation of both copies yields **two
independent maps** with distinct ids in the resulting storage / transferred
parameters; and a big map can never be `PACK`ed.

---

## 2. Tickets

A `ticket cty` is a non-forgeable, non-duplicable value representing an amount
of an abstract asset minted by a specific contract.

### 2.1 Value structure and type

A ticket value is a triple of (`script_typed_ir.ml:218-220`):

- a **ticketer** — the address that minted it. It is always the minting
  contract, set by the protocol; it can never be chosen freely by a contract.
- **contents** — a value of the **comparable** content type `cty`.
- an **amount** — a **strictly positive** natural number (an integer `≥ 1`).

The type `ticket cty` requires `cty` comparable (`script_typed_ir.ml:1362`,
`:2087-2090`). The amount is a positivity-constrained natural number: any
construction that would produce a zero or negative amount instead produces no
ticket (the option results below), and subtracting amounts is undefined when the
result would not be `≥ 1`; addition is ordinary natural addition
(`ticket_amount.mli:28-49`, `ticket_amount.ml:30-43`). There is **no** upper
bound on the amount — it is an unbounded natural number, and there is no
aggregate cap across tickets.

### 2.2 Non-duplicability

`ticket` types are **not duplicable** and **not packable**: any attempt to type
a `DUP` of a ticket, or to `PACK`/`UNPACK`/`EMIT` one, is rejected with
`Unexpected_ticket` (`script_ir_translator.ml:225`, `:1096`). Consequently a
contract cannot duplicate a ticket or smuggle one through `PACK`/`UNPACK`.
Tickets **may** be stored and transferred; ownership is tracked by the
protocol's ticket ledger (see §2.5).

### 2.3 Ticket instructions

| Instruction | Stack effect | Observable semantics |
|-------------|--------------|----------------------|
| `TICKET` | `cty : nat : S` → `option (ticket cty) : S` | Mints a ticket with `ticketer = SELF`, the given contents and amount. If amount is `0`, pushes `None`; otherwise `Some ticket` (`script_interpreter.ml:1630-1637`). Requires `cty` comparable (`script_ir_translator.ml:4610-4617`). |
| `TICKET_DEPRECATED` | `cty : nat : S` → `ticket cty : S` | Legacy form: mints unconditionally but **fails** with `Forbidden_zero_ticket_quantity` if amount is `0` (`script_interpreter.ml:1622-1629`). Only typeable in `legacy` mode (`script_ir_translator.ml:4618-4629`). |
| `READ_TICKET` | `ticket cty : S` → `pair address (pair cty nat) : ticket cty : S` | Reads the ticket non-destructively: pushes `(ticketer-as-address, (contents, amount))` and leaves the ticket on the stack. The address names the ticketer with the **default** entrypoint (`script_interpreter.ml:1638-1646`, `script_ir_translator.ml:1460`, `:4630-4639`). |
| `SPLIT_TICKET` | `ticket cty : pair nat nat : S` → `option (pair (ticket cty) (ticket cty)) : S` | Splits one ticket into two with the given amounts. Pushes `None` unless **both** amounts are `> 0` **and** their sum equals the original amount; on success the two tickets share `ticketer` and `contents` (`script_interpreter.ml:1647-1664`). |
| `JOIN_TICKETS` | `pair (ticket cty) (ticket cty) : S` → `option (ticket cty) : S` | Merges two tickets. Pushes `Some` (with summed amounts) iff the two ticketers are equal **and** the two contents are equal (under the comparable-value ordering of `cty`); otherwise `None` (`script_interpreter.ml:1665-1685`). The content types are required equal at type-check time (`script_ir_translator.ml:4651-4668`). |

`SPLIT_TICKET`/`JOIN_TICKETS` together preserve the total amount: the split
checks `amount_a + amount_b = amount` exactly, and the join sums the two
amounts.

### 2.4 Ticket amount bounds

The only bound enforced at the value level is **positivity**: minting or
splitting to a zero amount yields `None` (or the deprecated failure), and a join
can only increase amounts. The amount type is an unbounded `nat`.

### 2.5 Ticket accounting (observable via storage / operations)

After a successful execution the protocol computes a **ticket diff** describing
how the contract's owned ticket balances changed; the diff is determined by the
tickets reachable from the call argument, the old storage, the new storage and
the lazy-storage diff (`script_interpreter.ml:1920-1937`). A contract observes this
only **indirectly**: a ticket it stores remains owned by it; a ticket sent out
in a `TRANSFER_TOKENS` parameter (or to an implicit account) leaves its balance;
and attempting to send out more of a ticket than it owns makes the operation
fail. The underlying ticket-balance ledger is **not** directly readable from a
contract.

Two distinct mechanisms enforce ticket conservation, and they fail differently:

1. **Balance underflow (a protocol error).** When the ticket diff is applied,
   any update that would drive an owner's balance below zero fails the whole
   operation with `Negative_ticket_balance` (carrying the offending key and the
   would-be balance) (`ticket_storage.ml:27`, `:68-72`). This check happens after
   the script's code has finished, not while it executes.
2. **Arithmetic mismatch (an ordinary value, not an error).** Inside the
   interpreter, `SPLIT_TICKET` yields `None` when the two requested parts do not
   sum **exactly** to the original amount, and `JOIN_TICKETS` yields `None` when
   the ticketers or contents differ (`script_interpreter.ml:1647-1685`). These
   are ordinary `option` results; they do **not** raise `Negative_ticket_balance`
   or any other protocol error.

---

## 3. Global constants

A **global constant** is a Micheline expression registered on chain and
referenced from scripts by its hash. A reference is the `constant` primitive,
whose single argument is a string holding the base58check expression hash of the
target expression.

### 3.1 Expansion at parse time, purely syntactic

Before type-checking, the whole script (code and top-level) is **expanded**:
every `constant "<hash>"` node is replaced, in place, by the registered
expression for that hash (`global_constants_storage.ml:169-238`; applied at the
relevant parse entry points, `script_ir_translator.ml:5206`, `:5375`, `:6110`,
`:6119`).

Expansion is **purely syntactic**: it depends only on the Micheline tree and
not on Michelson types, and a registered expression may itself contain further
`constant` references, which are expanded in turn
(`global_constants_storage.ml:39-58`, `:185-225`). A `constant` node must have
exactly one string argument and no annotations, else
`Badly_formed_constant_expression` (`global_constants_storage.ml:196-223`); the
hash must resolve to a registered expression, else `Nonexistent_global`
(`global_constants_storage.ml:140-145`). Within one operation a given hash is
fetched at most once, even when referenced many times
(`global_constants_storage.ml:203-221`). The expanded tree is then fed to the
ordinary type-checker, so global constants are **not** a runtime feature: they
are entirely invisible once parsing completes.

### 3.2 Limits

Expansion is bounded (see [`§7`](./07-limits.md)):

- The fully expanded expression must not exceed the Micheline node-count and
  byte limits, else `Expression_too_large`
  (`global_constants_storage.ml:160-167`, `:227-232`).
- At **registration** time, the expanded expression's nesting depth must not
  exceed the maximum allowed global-constant depth, else `Expression_too_deep`
  (`global_constants_storage.ml:243-261`, `:270-275`).

### 3.3 Registration

A constant is registered outside Michelson execution, by a dedicated manager
operation (`global_constants_storage.ml:263-281`). At registration the
expression is expanded once, to check the size and depth limits above, but the
**unexpanded** form is what is stored, keyed by the expression hash of the
original expression (`:147-158`). Re-registering an already-registered
expression fails with `Expression_already_registered`
(`global_constants_storage.ml:278`).

---

## 4. On-chain views

A **view** is a named, read-only function declared at a contract's toplevel that
another contract can call with the `VIEW` instruction to read computed data
without producing any effect.

### 4.1 View declarations

Views are top-level `view` primitives, each with four arguments: a **name**
(string), an **input type**, an **output type**, and a **code** body
(`script_ir_translator.ml:2012-2030`). A `view` with any other number of
arguments fails with `Invalid_arity` (`script_ir_translator.ml:2029-2030`).

The name must be a string of **at most 31** characters over the charset
`[a-zA-Z0-9_.%@]`, else `View_name_too_long` / `Bad_view_name`
(`script_ir_translator.ml:1951-1973`). Two views with the same name in one
contract fail with `Duplicated_view_name` (`script_ir_translator.ml:2020`). A
view's code is type-checked as a function from the pair `(input, host storage)`
to `output`, where the storage type is the **host** contract's storage type
(`script_ir_translator.ml:2554-2603`).

### 4.2 The `VIEW` instruction

`VIEW name out_ty` has stack effect
`input : address : S` → `option out_ty : S`
(`script_interpreter.ml:453-635`).

Semantics: the `address` names the **target** contract; the instruction looks up
the named view there, runs it with the caller's `input` and the target's own
storage, and pushes `Some result` on success or `None` on any failure condition.

It is **read-only**: the called view runs with a transferred amount of `0`, the
target contract as `self`, the target's own storage and balance, and the
original payer, chain id, `now` and `level` (`script_interpreter.ml:528-543`,
`:610-629`). It cannot emit operations and cannot change the target's storage —
neither the lazy-storage diff nor any operations produced during the view's
execution are committed. The caller observes only the returned value.

`VIEW` pushes **`None`** — never failing the caller — in all of these cases
(`script_interpreter.ml:468-471`):

- the destination is not an originated contract (e.g. an implicit account or a
  rollup) (`script_interpreter.ml:473-475`);
- the target contract does not exist or has no script
  (`script_interpreter.ml:477-479`);
- the named view is absent from the target (`script_interpreter.ml:562-563`);
- the view's declared input/output types do not match the instruction's
  `out_ty` and the type of the pushed `input` (`script_interpreter.ml:597-599`).

On success the result is wrapped as `Some result`
(`script_interpreter.ml:600-635`). Gas is shared with the caller: a view call
that exhausts gas fails the **whole** operation — it is **not** turned into
`None`.

---

## 5. SAPLING

SAPLING provides a shielded-pool primitive. A `sapling_state {ms}` is **lazy
storage** (like `big_map`, §1) holding a shielded pool with a fixed memo size
`ms`; a `sapling_transaction {ms}` is an opaque transaction blob to be verified
against a state.

### 5.1 Types

- `sapling_state {ms}` (`script_typed_ir.ml:1355`) is **lazy storage** and
  behaves like a `big_map` for identity, diffing and copying
  (`lazy_storage_kind.mli:107-119`); its diff records new commitments,
  ciphertexts and nullifiers (`sapling_repr.ml:42-64`). Like `big_map`, it may
  appear only at lazy-storage positions and is **not packable**
  (`script_ir_translator.ml:1079`).
- `sapling_transaction {ms}` (`script_typed_ir.ml:1351`) is packable and
  duplicable, but not comparable.
- `sapling_transaction_deprecated {ms}` (`script_typed_ir.ml:1353`) is used only
  by the deprecated verify variant below.

The **memo size** `ms` is a fixed non-negative integer
(`sapling_repr.ml:66-92`); a state and any transaction verified against it must
have **matching** memo sizes.

### 5.2 `SAPLING_EMPTY_STATE`

`SAPLING_EMPTY_STATE ms` pushes a fresh empty state with memo size `ms`
(stack: `S` → `sapling_state {ms} : S`)
(`script_ir_translator.ml:3539-3546`, `script_interpreter.ml:1428-1430`).

### 5.3 `SAPLING_VERIFY_UPDATE`

Stack effect:
`sapling_transaction {ms} : sapling_state {ms} : S`
→ `option (pair bytes (pair int (sapling_state {ms}))) : S`
(`script_ir_translator.ml:3566-3578`; the state and transaction memo sizes must
be equal, else a memo-size error).

Semantics (`script_interpreter.ml:1431-1451`): the transaction is verified
against the current state using an **anti-replay** string formed by
concatenating the host contract's address with the chain id, in that order
(`script_interpreter.ml:1434-1437`). The state's stored roots and nullifiers
provide replay protection. On success it pushes
`Some (bound_data, (balance, new_state))` where:

- `bound_data` is the byte string carried by the transaction;
- `balance` is the transaction's net balance, as a **signed** integer;
- `new_state` is the **updated** state, with the transaction applied.

On verification failure it pushes `None` (`script_interpreter.ml:1451`).

The **deprecated** variant operates on `sapling_transaction_deprecated` and
returns the older shape `option (pair int (sapling_state {ms}))` — i.e.
**without** the `bytes` `bound_data` field (`script_ir_translator.ml:3547-3565`,
`script_interpreter.ml:1452-1468`). It is typeable only in `legacy` mode; in
non-legacy mode it fails with `Deprecated_instruction`.

The updated state surfaces as the contract's lazy storage at the end of
execution (§1.4), exactly as a `big_map` would.

---

## 6. Events (`EMIT`)

`EMIT %tag ty` lets a contract record a typed event in the operation receipt
without changing any state.

### 6.1 The instruction

`EMIT` comes in two forms (`script_ir_translator.ml:4674-4696`):

- `EMIT %tag` — the event type is taken from the top stack element; that type
  must be **packable and contain no `contract`** type
  (`script_ir_translator.ml:4676`).
- `EMIT %tag ty` — an explicit type, which must be packable and equal to the
  type of the top stack element (`script_ir_translator.ml:4685-4690`).

Stack effect: `data : S` → `operation : S`. The `%tag` is an entrypoint-style
annotation drawn from the entrypoint charset (`script_ir_translator.ml:4677`,
`:4690`); when absent it defaults to the **default** entrypoint name.

### 6.2 Observable result

`EMIT` produces an **internal operation** describing an event: a triple of the
event's type, its tag, and the **payload** — the data serialized in the optimized
binary form (`script_interpreter_defs.ml:597-619`). Because only packable types
are allowed, an event never carries lazy storage
(`script_interpreter_defs.ml:603-604`).

Like all internal operations, the event is pushed as an `operation` value and
takes effect only if the emitting contract returns it in its operation list
(§7). When applied, it appears in the receipt as an event result carrying the
type, tag and payload (`apply_internal_results.ml:47-52`, `:108`, `:418-448`),
consumes gas only (`:180-183`), makes **no** state change, and emits no further
operations.

---

## 7. Internal operations (`TRANSFER_TOKENS`, `CREATE_CONTRACT`, `SET_DELEGATE`)

These three instructions each push an `operation` value onto the stack. The
operation has **no effect by itself**: the protocol executes it only if the
contract returns it in the `list operation` that is the first component of its
result pair.

Each emitted operation is tagged with its **sender** (the emitting contract) and
a fresh **internal nonce** assigned in execution order
(`script_interpreter_defs.ml:716`, `:763`, `script_interpreter.ml:1314`). The
nonce ordering is the order in which the instructions execute.

### 7.1 `TRANSFER_TOKENS`

Stack: `param : mutez : contract 'p : S` → `operation : S`
(`script_interpreter.ml:1242-1248`, `script_interpreter_defs.ml:638-726`).

The shape of the emitted operation depends on the destination:

- **Implicit account** — a transfer to the implicit account carrying the
  destination and the amount; the parameter is `unit`
  (`script_interpreter_defs.ml:644-646`). A distinct ticket-bearing form is
  emitted when the parameter is a ticket (`:647-661`).
- **Originated (smart) contract** — a transfer carrying the destination, the
  amount, the target **entrypoint**, and the parameter value; any lazy storage
  in the parameter is extracted into a **temporary** diff so that big maps and
  sapling states can be passed across the call
  (`script_interpreter_defs.ml:662-692`).
- **Rollup** destinations produce the corresponding rollup transaction
  operations (`:693-714`) — out of scope here.

Observable contents in every case: the destination address, the transferred
amount, the target entrypoint, and the parameter.

### 7.2 `CREATE_CONTRACT`

Stack: `option key_hash : mutez : 'storage : S` → `operation : address : S`
(`script_interpreter.ml:1290-1305`, `script_interpreter_defs.ml:728-768`).

It emits an **origination** operation (`script_interpreter_defs.ml:751-762`)
carrying: a credit (debited from the creating contract), an optional delegate
(the popped `option key_hash`), the script code (the static argument of the
instruction), and the initial storage (the popped value, with its lazy storage
extracted into a temporary diff).

The instruction **immediately** pushes the **address** of the
contract-to-be — an address with the default entrypoint naming the future
contract (`script_interpreter.ml:1301-1304`) — so that the rest of the code can
refer to it before the origination is applied.

**Address derivation (observable).** The originated address is the `KT1…`
contract hash computed from the current **origination nonce**, which is the pair
`(operation hash, origination index)` (`contract_repr.ml:169`,
`contract_storage.ml:532-535`). The hash is the Blake2b-based hash of the
binary encoding of that origination nonce (`contract_hash.ml:45-51`,
`origination_nonce.ml:28-43`). The origination index starts at `0` within an
operation and increases by one per origination, so a contract can predict the
address it just created relative to the others it originates; but the address
also depends on the enclosing operation hash, which a contract cannot read.

### 7.3 `SET_DELEGATE`

Stack: `option key_hash : S` → `operation : S`
(`script_interpreter.ml:1306-1325`). It emits a **delegation** operation
(`script_interpreter.ml:1312-1322`): `Some kh` sets the delegate to `kh`, `None`
removes the delegate. It carries no lazy storage (`script_interpreter.ml:1323`).

### 7.4 Ordering and execution

Within one contract, operations are produced onto the stack and assembled (via
`CONS`) into the returned `list operation`; the order of that list is whatever
the contract chooses. When the contract finishes, this list — in that order — is
handed to the protocol (`script_interpreter.ml:1896-1898`).

The protocol then executes the internal operations **depth-first**
(`apply.ml:1688-1730`): when an operation is itself a contract call that emits a
new list of operations, those emitted operations run before the emitter's later
siblings, and within each level in the emitter's declared order
(`apply.ml:1724-1728`). A breadth-first order would instead run all of one
level's operations before descending, and is observably different.

If any internal operation fails, the whole operation fails and every internal
operation not yet executed is marked **skipped** in the receipt
(`apply.ml:1708-1723`). An internal nonce that has already been executed cannot
be executed again; doing so fails with `Internal_operation_replay`
(`apply.ml:1696-1698`).

A contract therefore observes: (1) the operations it returns run **after** its
own code finishes; (2) in the order of its returned list; (3) depth-first with
respect to nested calls; and (4) any downstream failure rolls back the entire
operation.

**The address pushed by `CREATE_CONTRACT` is the address the contract will
actually have.** The address is pushed onto the stack in the **same** execution
step (`script_interpreter_defs.ml:748-749`, `script_interpreter.ml:1301-1304`),
*before* the deferred origination operation runs, and the contract later
originated by that operation has exactly the pushed address — the two always
coincide. If a downstream failure rolls the origination back, the whole
operation fails — there is no observable state in which the pushed address
survives but names a different contract.
