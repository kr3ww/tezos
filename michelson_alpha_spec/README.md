# Michelson (Tezos protocol `alpha`) — Implementation Specification

This directory contains a **self-contained, informal specification** of the
Michelson component of the Tezos Layer-1 protocol, as it is **actually
implemented** in `src/proto_alpha/lib_protocol`.

The goal of this document is to describe everything about Michelson that is
**observable from the outside** — i.e. everything that a reimplementation of
Michelson in another language would need to know in order to be **100 %
behaviourally compatible** with the reference OCaml implementation:

- the Michelson **type system**,
- the **semantics** of the Michelson interpreter,
- the **gas model** (exactly reproducible numbers),
- the exact **errors** produced by the protocol and their JSON presentation,
- the exact **limits** (what is limited and the value of each limit).

## Intended audience

Whoever wants to **reimplement Michelson** in another language and wants to be
100 % compatible with the existing implementation.

The reader is **not** assumed to have read the existing reference
documentation (`docs/alpha/michelson.rst`). This specification is standalone;
some overlap with that reference is intentional.

## What this document is and is not

- It is **informal**. It does not formalize Michelson in a specific formal
  system (such as Ott or Rocq/Coq). It is written in prose, tables and
  pseudo-rules.
- It describes **observable behaviour only**. It deliberately omits
  implementation choices that cannot be observed from a Michelson contract.
  In particular, the facts that the implementation relies on OCaml GADTs, and
  that the interpreter is written in tail-recursive (CPS) style, are **not**
  part of the specification.

### Specification conventions

- The specification is **language-neutral**. Every required behaviour, value
  domain, number, error and limit is stated in prose, tables and pseudo-rules
  that stand on their own. A reader can build a 100 %-compatible
  reimplementation **without reading a single line of the OCaml reference
  implementation**.
- Values are described by their **observable domains** (e.g. "a non-negative
  integer in `[0, 2⁶³ − 1]`"), never by the OCaml types used to represent them.
- Some sections carry parenthetical **source pointers** of the form
  `file:line` (relative to `src/proto_alpha/lib_protocol` unless an absolute
  path is given). These pointers are **non-normative**: they let a reader
  cross-check a claim against the pinned reference commit, but the text never
  depends on them. They may be skipped entirely.
- "Observable" means observable by a Michelson contract or by an external
  caller through the protocol's results (returned storage, emitted operations,
  diffs, gas consumed, and errors). Anything that cannot change such an
  observation is out of scope, even when the reference implementation does it.

### In scope

- The typed Michelson type system (types and their properties).
- The typing of values and instructions.
- The operational semantics of every Michelson instruction.
- The gas model and every exact cost constant / formula.
- Every error the protocol can raise from Michelson, and its JSON shape.
- Every limit and its exact value.
- Protocol-integrated, contract-observable features: big maps / lazy storage,
  tickets, global constants, on-chain views, SAPLING, events (`EMIT`), and the
  internal operations emitted by the interpreter (`TRANSFER_TOKENS`,
  `CREATE_CONTRACT`, `SET_DELEGATE`) insofar as they are observable from a
  contract.
- The **binary** format of Micheline (needed to specify `PACK` / `UNPACK`).

### Out of scope

- The **textual** (concrete-syntax) format of Micheline.
- Michelson **macros** (they belong to the client, not the protocol).
- The `script_native` native contracts (CLST / sTEZ).

## Pinned version (snapshot semantics)

This specification describes Michelson at a **fixed point** in the repository
history. All facts, numbers and behaviours below are pinned to:

| Item | Value |
|------|-------|
| Git commit | `fce8dfcf14b7815dad19f87adc036f20dd2966ca` |
| Protocol hash | `ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK` |
| Environment version (`expected_env_version`) | `17` |
| Source tree | `src/proto_alpha/lib_protocol` |

Michelson changes little nowadays, so keeping a document like this in sync has
become low-effort — which is precisely what makes such a specification both
feasible and valuable.

## How to read this specification

The specification is split into the following linked documents. Read them in
order for a first pass; use them as a reference afterwards.

| # | Document | Contents |
|---|----------|----------|
| 1 | [01-overview.md](./01-overview.md) | Execution model, scripts, the elaboration/execution pipeline, conventions used throughout |
| 2 | [02-micheline.md](./02-micheline.md) | The Micheline data model and its **binary** encoding |
| 2b | [02b-value-representation.md](./02b-value-representation.md) | How each Michelson type's values are written as Micheline trees (the form `PACK` and storage serialize) |
| 3 | [03-type-system.md](./03-type-system.md) | Types and their properties (comparable, passable, storable, pushable, packable, big-map value, duplicable); typing of values; type-size limits |
| 4a | [04a-instructions-stack-control.md](./04a-instructions-stack-control.md) | Stack, control-flow and data-construction instructions |
| 4b | [04b-instructions-arithmetic-logic.md](./04b-instructions-arithmetic-logic.md) | Comparison, boolean, bitwise, arithmetic and string/bytes instructions |
| 4c | [04c-instructions-collections-crypto.md](./04c-instructions-collections-crypto.md) | Collection, crypto/hashing and `PACK`/`UNPACK` instructions |
| 4d | [04d-instructions-blockchain-tickets.md](./04d-instructions-blockchain-tickets.md) | Blockchain/context, contract, ticket, SAPLING, event and address-registry instructions |
| 5 | [05-gas-model.md](./05-gas-model.md) | The gas accounting model, the contract cache, cost-function structure, input-size metrics, and the full numeric cost tables |
| 6 | [06-errors.md](./06-errors.md) | Every error, its triggering condition, and its JSON presentation |
| 7 | [07-limits.md](./07-limits.md) | Exhaustive list of what is limited and each limit's value |
| 8 | [08-protocol-features.md](./08-protocol-features.md) | Big maps / lazy storage, tickets, global constants, on-chain views, SAPLING, events, internal operations |

The per-instruction document (§4) is split into four files (`04a`–`04d`) to
keep each manageable; together they cover all 111 instruction primitives.

The **completeness checklist** below tracks coverage. The specification is
considered complete when every instruction, type, error, limit, and gas cost
in the checklist is covered.

---

## Completeness checklist

Legend: `[ ]` not yet covered · `[x]` covered.

### Types (34 primitives)

`unit`, `never`, `bool`, `int`, `nat`, `string`, `bytes`, `mutez`,
`key_hash`, `key`, `signature`, `timestamp`, `address`, `chain_id`,
`option`, `pair`, `or`, `list`, `set`, `map`, `big_map`, `lambda`,
`contract`, `operation`, `ticket`, `sapling_state`, `sapling_transaction`,
`sapling_transaction_deprecated`, `bls12_381_g1`, `bls12_381_g2`,
`bls12_381_fr`, `chest`, `chest_key`, `tx_rollup_l2_address` (deprecated).

- [x] Type table with comparability / passability / storability / pushability
      / packability / big-map-value / duplicability properties (→ §3)

### Instructions (111 primitives)

Control / stack: `DROP`, `DUP`, `SWAP`, `DIG`, `DUG`, `PUSH`, `UNIT`,
`LAMBDA`, `LAMBDA_REC`, `EXEC`, `APPLY`, `DIP`, `FAILWITH`, `IF`, `IF_NONE`,
`IF_LEFT`, `IF_CONS`, `LOOP`, `LOOP_LEFT`, `MAP`, `ITER`, `CAST`, `RENAME`,
`NEVER`, `STEPS_TO_QUOTA`.

Pairs / options / unions: `PAIR`, `UNPAIR`, `CAR`, `CDR`, `SOME`, `NONE`,
`LEFT`, `RIGHT`.

Comparison / boolean / bitwise: `COMPARE`, `EQ`, `NEQ`, `LT`, `GT`, `LE`,
`GE`, `AND`, `OR`, `XOR`, `NOT`, `LSL`, `LSR`.

Arithmetic: `NEG`, `ABS`, `ISNAT`, `INT`, `NAT`, `BYTES`, `ADD`, `SUB`,
`SUB_MUTEZ`, `MUL`, `EDIV`.

Strings / bytes: `CONCAT`, `SIZE`, `SLICE`, `PACK`, `UNPACK`.

Collections: `CONS`, `NIL`, `EMPTY_SET`, `EMPTY_MAP`, `EMPTY_BIG_MAP`,
`MEM`, `GET`, `UPDATE`, `GET_AND_UPDATE`.

Crypto / hashing: `HASH_KEY`, `CHECK_SIGNATURE`, `BLAKE2B`, `SHA256`,
`SHA512`, `KECCAK`, `SHA3`, `PAIRING_CHECK`, `OPEN_CHEST`.

Blockchain / context: `AMOUNT`, `BALANCE`, `NOW`, `LEVEL`, `SELF`,
`SELF_ADDRESS`, `SENDER`, `SOURCE`, `CHAIN_ID`, `MIN_BLOCK_TIME`,
`TOTAL_VOTING_POWER`, `VOTING_POWER`, `ADDRESS`, `CONTRACT`,
`IMPLICIT_ACCOUNT`, `IS_IMPLICIT_ACCOUNT`, `CREATE_CONTRACT`,
`CREATE_ACCOUNT` (deprecated), `TRANSFER_TOKENS`, `SET_DELEGATE`, `VIEW`,
`EMIT`.

Tickets: `TICKET`, `TICKET_DEPRECATED`, `READ_TICKET`, `SPLIT_TICKET`,
`JOIN_TICKETS`.

SAPLING: `SAPLING_EMPTY_STATE`, `SAPLING_VERIFY_UPDATE`.

Address registry: `INDEX_ADDRESS`, `GET_ADDRESS_INDEX`.

Deprecated/removed surface: `CREATE_ACCOUNT`, `STEPS_TO_QUOTA`,
`TICKET_DEPRECATED`, `SAPLING_TRANSACTION_DEPRECATED`.

- [x] Typing + operational semantics for every instruction (→ §4a–§4d)

### Data / value constructors

`Unit`, `True`, `False`, `Pair`, `Left`, `Right`, `Some`, `None`, `Elt`,
`Lambda_rec`, `Ticket`.

- [x] Value typing, Micheline representation and binary encoding (→ §2, §2b, §3)

### Gas model

- [x] Accounting model, gas units (milligas), block/operation limits (→ §5)
- [x] Contract cache (deserialization/elaboration gas skipped on a cache hit) (→ §5)
- [x] Cost-function structure and input-size metrics (→ §5)
- [x] Per-instruction interpreter cost table (full numbers) (→ §5)
- [x] Type / unparsing / parsing / comparison / serialization cost tables (→ §5)
- [x] Carbonated storage, tickets, global constants, SAPLING costs (→ §5)

### Errors

- [x] Enumeration of every Michelson-related error, trigger, and JSON shape (→ §6)

### Limits

- [x] Exhaustive limit table with each value (→ §7)

### Protocol-integrated features

- [x] Big maps / lazy storage (→ §8)
- [x] Tickets (→ §8)
- [x] Global constants (→ §8)
- [x] On-chain views (→ §8)
- [x] SAPLING (→ §8)
- [x] Events / `EMIT` (→ §8)
- [x] Internal operations (`TRANSFER_TOKENS`, `CREATE_CONTRACT`, `SET_DELEGATE`) (→ §8)
