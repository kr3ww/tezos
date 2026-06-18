# Michelson Instructions — Stack, Control Flow & Data Construction (Tezos protocol `alpha`)

*This is document §4a of the Michelson `alpha` specification, pinned to commit
`fce8dfcf14b7815dad19f87adc036f20dd2966ca` (protocol
`ProtoALphaALphaALphaALphaALphaALphaALphaALphaDdp3zK`, environment version `17`).
See [README.md](./README.md) for the index and scope.*

Unless an absolute path is given, all `path:line` citations are **relative to**
`src/proto_alpha/lib_protocol`.

This document specifies the **stack-manipulation**, **control-flow**, **lambda**
and **basic data-construction** instructions. The other instruction documents
cover the remaining instructions:

- [`./04b-instructions-arithmetic-logic.md`](./04b-instructions-arithmetic-logic.md) —
  comparison, boolean, bitwise, arithmetic, string/bytes.
- [`./04c-instructions-collections-crypto.md`](./04c-instructions-collections-crypto.md) —
  lists, sets, maps, big maps.
- [`./04d-instructions-blockchain-tickets.md`](./04d-instructions-blockchain-tickets.md) —
  crypto/hashing, blockchain/context, tickets, SAPLING, operations.

Companion documents: typing notation and type properties are in
[`./03-type-system.md`](./03-type-system.md); the gas model in
[`./05-gas-model.md`](./05-gas-model.md); errors in
[`./06-errors.md`](./06-errors.md); numeric-argument bounds in
[`./07-limits.md`](./07-limits.md); protocol-observable features (lambdas as
values, operations) in [`./08-protocol-features.md`](./08-protocol-features.md).

---

## Conventions

A Michelson stack is written **top-of-stack on the LEFT**:
`a : b : S` denotes a stack whose top element has type `a`, second element type
`b`, and `S` the (possibly empty) remainder. The empty stack is written `[]`.
A typing rule is written `INSTR : before ⟶ after`.

Each instruction is type-checked once (elaboration, `script_ir_translator.ml`,
function `parse_instr`) and then executed deterministically by the interpreter
(`script_interpreter.ml`, the mutually-recursive `step`/`next` functions inside
module `Raw`). Source citations below point at the **typing** arm in
`script_ir_translator.ml` and the **runtime** arm in `script_interpreter.ml`.

**Numeric arguments.** Instructions taking a literal natural argument `n`
(`DROP n`, `DUP n`, `DIG n`, `DUG n`, `DIP n`, `PAIR n`, `UNPAIR n`) parse `n`
through `parse_uint10` (`script_ir_translator.ml:1453`): `n` must be a
non-negative `Int` literal in `0 .. 1023`; anything else raises
`Invalid_syntactic_constant`. See [`./07-limits.md`](./07-limits.md) §8.

**Gas.** Executing an instruction charges a per-instruction cost; running a
control-flow continuation (loop iteration, `DIP` restore, collection traversal
step) charges an additional continuation cost. Each instruction below states its
exact cost — a constant or a closed-form formula — in **milligas**
(`1 gas = 1000 milligas`), reproduced from [`./05-gas-model.md`](./05-gas-model.md)
§C. Where a cost depends on operand sizes, the size metric is given (typically
the byte length of the operand; for an `int`/`nat` value `v` the byte length is
`⌊(7 + numbits|v|)/8⌋`, where `numbits` is the number of bits in its binary
representation). All gas arithmetic is exact integer arithmetic; `>>` denotes
floor-division by a power of two (`x >> k` = `⌊x / 2ᵏ⌋`). Elaboration of the
`n`-argument instructions additionally charges `50·n` milligas at typing time.

**Annotations.** Type/variable/field annotations are accepted (and ignored for
behaviour) where the typing arm calls `check_var_annot`, `check_constr_annot`,
etc.; rejected where it calls `error_unexpected_annot`. Annotations are not
observable at runtime and are not specified further here (see
[`./03-type-system.md`](./03-type-system.md) §E).

---

# 1. Stack manipulation

## `DROP` / `DROP n`

- **Syntax:** `DROP` (≡ `DROP 1`) or `DROP n` with `0 ≤ n ≤ 1023`.
- **Typing:**
  - `DROP : a : S ⟶ S` (`script_ir_translator.ml:2850`).
  - `DROP n` removes the top `n` elements: `a₁ : … : aₙ : S ⟶ S`. The stack must
    have at least `n` elements (`script_ir_translator.ml:2854`).
- **Semantics:** pops the top element (`script_interpreter.ml:657`). `DROP n`
  pops `n` elements (`script_interpreter.ml:1410`). `DROP 0` is a
  no-op.
- **Errors:** `DROP n` on a too-short stack → `Bad_stack` (typing). More than
  one argument → `Invalid_arity` (the message cites expected arity 1,
  `script_ir_translator.ml:2878`). See [`./06-errors.md`](./06-errors.md).
- **Gas:** `DROP` (≡ `DROP 1`) costs **10 milligas** (constant). `DROP n` costs
  `30 + 2·n + ⌊n/2⌋ + ⌊n/8⌋` milligas. (See [§5](./05-gas-model.md) for
  derivation.)
- **Notes:** none.

## `DUP` / `DUP n`

- **Syntax:** `DUP` (≡ `DUP 1`) or `DUP n` with `1 ≤ n ≤ 1023`. `DUP 0` is
  **invalid**.
- **Typing:**
  - `DUP : a : S ⟶ a : a : S`, where `a` must be **duplicable**
    (`script_ir_translator.ml:2882`).
  - `DUP n` copies the `n`-th element (1-indexed from the top) to the top:
    `a₁ : … : aₙ : S ⟶ aₙ : a₁ : … : aₙ : S`. The copied type `aₙ` must be
    duplicable (`script_ir_translator.ml:2893`).
- **Semantics:** `DUP` pushes a copy of the top (`script_interpreter.ml:660`).
  `DUP n` reads the `n`-th element and pushes it
  (`script_interpreter.ml:1608`). The copy is a structural duplicate; values are
  immutable so this is observationally a shared value.
- **Errors:**
  - Non-duplicable type (any type containing a `ticket`) → `Non_dupable_type`
    (typing; `check_dupable_ty`, `script_ir_translator.ml:2889`/`:2923`). See
    [`./03-type-system.md`](./03-type-system.md) for the duplicability rule.
  - `DUP 0` → `Dup_n_bad_argument` (`script_ir_translator.ml:2913`).
  - `DUP n` deeper than the stack → `Bad_stack` (`:2908`).
- **Gas:** `DUP` (≡ `DUP 1`) costs **10 milligas** (constant). `DUP n` costs
  `20 + n + ⌊n/4⌋` milligas. (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** `DUP n` is the way to copy a deep element; `DUP` of a non-comparable
  but duplicable type is allowed (only `ticket`-containing types are forbidden).

## `SWAP`

- **Syntax:** `SWAP`.
- **Typing:** `SWAP : a : b : S ⟶ b : a : S` (`script_ir_translator.ml:2969`).
- **Semantics:** exchanges the top two elements (`script_interpreter.ml:661`).
- **Errors:** fewer than two elements → `Bad_stack` (typing).
- **Gas:** **10 milligas** (constant). (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** none.

## `DIG n`

- **Syntax:** `DIG n` with `0 ≤ n ≤ 1023`.
- **Typing:** brings the `(n+1)`-th element to the top:
  `a₀ : … : aₙ₋₁ : aₙ : S ⟶ aₙ : a₀ : … : aₙ₋₁ : S`. The stack must have at least
  `n+1` elements (`script_ir_translator.ml:2927`).
- **Semantics:** removes the element at depth `n` (0-indexed) and pushes it on
  top, preserving the order of the elements above it
  (`script_interpreter.ml:1386`). `DIG 0` is a no-op.
- **Errors:** stack too short → `Bad_stack` (typing, `:2940`). Wrong number of
  arguments → `Invalid_arity` (`:2950`).
- **Gas:** `6·n + ⌊n/2⌋ + ⌊n/4⌋ + 30` milligas. (See [§5](./05-gas-model.md)
  for derivation.)
- **Notes:** none.

## `DUG n`

- **Syntax:** `DUG n` with `0 ≤ n ≤ 1023`.
- **Typing:** the inverse of `DIG n`; takes the top element and buries it at
  depth `n`: `a : b₁ : … : bₙ : S ⟶ b₁ : … : bₙ : a : S`. The stack must have at
  least `n+1` elements (`script_ir_translator.ml:2952`).
- **Semantics:** pops the top value and reinserts it below the next `n` elements
  (`script_interpreter.ml:1396`). `DUG 0` is a no-op.
- **Errors:** stack too short → `Bad_stack` (typing, `:2958`/`:2963`). Wrong
  number of arguments → `Invalid_arity` (`:2967`).
- **Gas:** `6·n + ⌊n/2⌋ + ⌊n/4⌋ + 35` milligas. (See [§5](./05-gas-model.md)
  for derivation.)
- **Notes:** none.

## `PUSH ty x`

- **Syntax:** `PUSH ty x` where `ty` is a type expression and `x` a value
  literal of that type.
- **Typing:** `PUSH ty x : S ⟶ ty : S`. `ty` must be **pushable** (parsed by
  `parse_packable_ty`, which forbids `operation`, `ticket`, `big_map`,
  `sapling_state`, `contract`); `x` is parsed against `ty` with
  `allow_forged_tickets:false` and `allow_forged_lazy_storage_id:false`
  (`script_ir_translator.ml:2974`).
- **Semantics:** pushes the constant value `x` onto the stack
  (`script_interpreter.ml:664`). The value is computed once at elaboration; the
  step merely pushes it.
- **Errors:** non-pushable `ty`, or `x` not a valid literal of `ty` → typing
  errors (e.g. `Invalid_constant`, `Unexpected_forged_value`). See
  [`./03-type-system.md`](./03-type-system.md) for pushability and
  [`./06-errors.md`](./06-errors.md).
- **Gas:** **10 milligas** (constant) at runtime; the parsing of the literal `x`
  against `ty` is charged at elaboration time (data-parsing costs, see
  [§5](./05-gas-model.md) §C.6). (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** none.

## `UNIT`

- **Syntax:** `UNIT`.
- **Typing:** `UNIT : S ⟶ unit : S` (`script_ir_translator.ml:2992`).
- **Semantics:** pushes the unique `Unit` value (`script_interpreter.ml:666`).
- **Errors:** none beyond annotation checks.
- **Gas:** **10 milligas** (constant). (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** none.

## `RENAME`

- **Syntax:** `RENAME`.
- **Typing:** `RENAME : a : S ⟶ a : S` (the stack is unchanged;
  `script_ir_translator.ml:4227`).
- **Semantics:** a **no-op**. It is erased during elaboration: no runtime step is
  emitted, so there is no per-instruction gas charge.
- **Errors:** only annotation checks (`check_var_annot`).
- **Gas:** none (erased at elaboration).
- **Notes:** historically existed to rewrite variable/type annotations; since
  annotations are not observable it is purely cosmetic.

## `CAST ty`

- **Syntax:** `CAST ty`.
- **Typing:** `CAST ty : a : S ⟶ a : S`, **requiring** `ty` to be equal to the
  top-of-stack type `a` (checked with `ty_eq`;
  `script_ir_translator.ml:4215`).
- **Semantics:** a **no-op** when typing succeeds: it is erased during
  elaboration, so there is no runtime step and no per-instruction gas charge.
- **Errors:** if `ty` differs from `a` → a type-equality error
  (`Inconsistent_types`). See [`./06-errors.md`](./06-errors.md).
- **Gas:** none at runtime; the `ty_eq` comparison is charged at elaboration.
- **Notes:** because Michelson type equality ignores annotations, `CAST` cannot
  change the runtime type; it only re-checks/rewrites annotations.

---

# 2. Data construction

## `PAIR` / `PAIR n`

- **Syntax:** `PAIR` (≡ `PAIR 2`) or `PAIR n` with `2 ≤ n ≤ 1023`.
- **Typing:**
  - `PAIR : a : b : S ⟶ pair a b : S` (`script_ir_translator.ml:3061`).
  - `PAIR n` folds the top `n` elements into a right-comb pair:
    `a₁ : … : aₙ : S ⟶ pair a₁ a₂ … aₙ : S`, i.e.
    `(a₁, (a₂, (…, aₙ)))` (`script_ir_translator.ml:3067`).
- **Semantics:** `PAIR` pops `a` (top) and `b` and pushes the pair `(a, b)`
  (`script_interpreter.ml:698`). `PAIR n` builds the nested comb
  from the top `n` elements in order (`script_interpreter.ml:1552`).
- **Errors:** `PAIR n` with `n < 2` → `Pair_bad_argument`
  (`script_ir_translator.ml:3086`). Stack too short → `Bad_stack`.
- **Gas:** `PAIR` (≡ `PAIR 2`) costs **10 milligas** (constant). `PAIR n` costs
  `3·(n−2) + ⌊(n−2)/4⌋ + 40` milligas. (See [§5](./05-gas-model.md) for
  derivation.)
- **Notes:** `PAIR n` produces the canonical right-leaning comb used by `GET k`
  / `UPDATE k` / `UNPAIR n`.

## `UNPAIR` / `UNPAIR n`

- **Syntax:** `UNPAIR` (≡ `UNPAIR 2`) or `UNPAIR n` with `2 ≤ n ≤ 1023`.
- **Typing:**
  - `UNPAIR : pair a b : S ⟶ a : b : S` (`script_ir_translator.ml:3143`).
  - `UNPAIR n` decomposes a right-comb of `n` fields:
    `pair a₁ … aₙ : S ⟶ a₁ : … : aₙ : S` (`script_ir_translator.ml:3092`).
- **Semantics:** `UNPAIR` splits the top pair, pushing the left component above
  the right (`script_interpreter.ml:701`). `UNPAIR n` unfolds the comb into `n`
  separate elements (`script_interpreter.ml:1567`).
- **Errors:** `UNPAIR n` with `n < 2` → `Unpair_bad_argument`
  (`script_ir_translator.ml:3113`). Top element not a comb of the required depth
  → `Bad_stack`.
- **Gas:** `UNPAIR` (≡ `UNPAIR 2`) costs **10 milligas** (constant). `UNPAIR n`
  costs `4·(n−2) + 30` milligas. (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** none.

## `CAR`

- **Syntax:** `CAR`.
- **Typing:** `CAR : pair a b : S ⟶ a : S` (`script_ir_translator.ml:3147`).
- **Semantics:** pushes the left component of the top pair, discarding the right
  (`script_interpreter.ml:704`).
- **Errors:** top not a pair → `Bad_stack`.
- **Gas:** **10 milligas** (constant). (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** none.

## `CDR`

- **Syntax:** `CDR`.
- **Typing:** `CDR : pair a b : S ⟶ b : S` (`script_ir_translator.ml:3151`).
- **Semantics:** pushes the right component of the top pair, discarding the left
  (`script_interpreter.ml:707`).
- **Errors:** top not a pair → `Bad_stack`.
- **Gas:** **10 milligas** (constant). (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** none.

## `SOME`

- **Syntax:** `SOME`.
- **Typing:** `SOME : a : S ⟶ option a : S` (`script_ir_translator.ml:2997`).
- **Semantics:** wraps the top value in `Some` (`script_interpreter.ml:668`).
- **Errors:** none beyond annotation checks.
- **Gas:** **10 milligas** (constant). (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** none.

## `NONE ty`

- **Syntax:** `NONE ty`.
- **Typing:** `NONE ty : S ⟶ option ty : S` (`script_ir_translator.ml:3002`).
- **Semantics:** pushes the `None` value of `option ty`
  (`script_interpreter.ml:670`).
- **Errors:** `ty` must be a valid (any) type.
- **Gas:** **10 milligas** (constant). (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** none.

## `LEFT ty`

- **Syntax:** `LEFT ty` (`ty` is the type of the **right** branch).
- **Typing:** `LEFT tr : a : S ⟶ or a tr : S` (`script_ir_translator.ml:3156`).
- **Semantics:** wraps the top value as the left injection `L`
  (`script_interpreter.ml:711`).
- **Errors:** `ty` must be a valid type.
- **Gas:** **10 milligas** (constant). (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** none.

## `RIGHT ty`

- **Syntax:** `RIGHT ty` (`ty` is the type of the **left** branch).
- **Typing:** `RIGHT tl : b : S ⟶ or tl b : S` (`script_ir_translator.ml:3165`).
- **Semantics:** wraps the top value as the right injection `R`
  (`script_interpreter.ml:713`).
- **Errors:** `ty` must be a valid type.
- **Gas:** **10 milligas** (constant). (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** none.

---

# 3. Lambdas and application

A lambda value is either a **plain lambda** or a **recursive lambda** (one that
can call itself; produced by `LAMBDA_REC`). Their value form and packability are
described in [`./08-protocol-features.md`](./08-protocol-features.md) and
[`./02-data-model.md`](./02-data-model.md).

## `LAMBDA ty1 ty2 code`

- **Syntax:** `LAMBDA ty1 ty2 code`, where `code` is the lambda body (a
  sequence), `ty1` the parameter type, `ty2` the result type.
- **Typing:** `LAMBDA ty1 ty2 code : S ⟶ lambda ty1 ty2 : S`. The body `code` is
  elaborated in a fresh stack `ty1 : []` and must produce exactly `ty2 : []`
  (`script_ir_translator.ml:3711`). The body is type-checked in a lambda
  context, which forbids the context-reading instructions `SELF`, `AMOUNT`,
  etc. — see
  [`./04d-instructions-blockchain-tickets.md`](./04d-instructions-blockchain-tickets.md).
- **Semantics:** pushes the (already-elaborated) closure value onto the stack
  (`script_interpreter.ml:1154`). No body code runs at this point.
- **Errors:** body whose final stack differs from `ty2 : []` → typing errors
  (`Bad_stack` / `Unmatched_branches`); use of a context-forbidden instruction
  inside the body → the corresponding typing error.
- **Gas:** **10 milligas** (constant) at runtime; the body is elaborated at
  typing time (charged there). (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** a lambda captures **no** stack state; it is a pure closed term.

## `LAMBDA_REC ty1 ty2 code`

- **Syntax:** `LAMBDA_REC ty1 ty2 code`.
- **Typing:** `LAMBDA_REC ty1 ty2 code : S ⟶ lambda ty1 ty2 : S`. The body is
  elaborated in the stack `ty1 : lambda ty1 ty2 : []` — that is, the recursive
  function itself is available as the second stack element — and must produce
  `ty2 : []` (`script_ir_translator.ml:3737`).
- **Semantics:** pushes the recursive lambda value via the same push step as
  `LAMBDA` (`script_interpreter.ml:1154`). When later executed (see
  `EXEC`/`APPLY`), the body is run with the recursive lambda re-pushed beneath
  the argument so the body may call itself.
- **Errors:** as for `LAMBDA`.
- **Gas:** **10 milligas** (constant). (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** the only way to write self-recursion in Michelson. The captured
  self-reference is observable when packing (`PACK`) the lambda — see
  [`./02-data-model.md`](./02-data-model.md).

## `EXEC`

- **Syntax:** `EXEC`.
- **Typing:** `EXEC : a : lambda a b : S ⟶ b : S`. The argument type must equal
  the lambda's parameter type (`script_ir_translator.ml:3766`).
- **Semantics:** pops the argument and the lambda, then runs the lambda body on a
  fresh stack containing only the argument
  (`script_interpreter.ml:433`). Precisely:
  - for a plain lambda, the body executes with stack `arg : []`;
  - for a recursive lambda `lam`, the body executes with stack
    `arg : lam : []` (the lambda re-pushed beneath the argument).
  When the body finishes, its single result `b` is pushed onto the **caller's**
  stack `S` (the rest of the caller stack is preserved across the call).
- **Errors:** argument type mismatch → typing error. At runtime the body may
  raise any error the body instructions can raise (e.g. `Reject` from
  `FAILWITH`, gas exhaustion).
- **Gas:** **10 milligas** (constant) for setting up the call frame; the body
  charges its own instructions. (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** the body cannot see or modify the caller's stack beyond consuming
  the single argument and producing the single result.

## `APPLY`

- **Syntax:** `APPLY`.
- **Typing:** `APPLY : a : lambda (pair a b) c : S ⟶ lambda b c : S`. The
  captured type `a` (the **left** field of the lambda's parameter pair) must be
  **packable** with `allow_contract:false`, and equal to the type of the captured
  value (`script_ir_translator.ml:3773`).
- **Semantics:** partially applies the lambda by fixing its first (captured)
  argument. The popped value `a` and remaining lambda are combined into a new
  lambda of type `lambda b c` whose body first pushes the captured constant,
  pairs it with the real argument, and then runs the original lambda
  (`script_interpreter.ml:1149`). For a recursive lambda the construction wraps
  it in a non-recursive lambda that rebuilds the tuple and applies the recursive
  lambda.
- **Errors:** captured type not packable, or value/type mismatch → typing errors
  (`check_packable`, `Inconsistent_types`). At runtime the only failure is gas
  exhaustion while unparsing/serializing the captured value.
- **Gas:** **140 milligas** (constant) when applying a plain lambda, **220
  milligas** when applying a recursive lambda; plus the serialization cost of
  embedding the captured constant. (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** because the captured value is embedded as a `PUSH` constant in the
  produced lambda, the captured type must be pushable/packable — this is why
  `operation`, `ticket`, etc. cannot be captured.

---

# 4. Control flow

## `DIP code` / `DIP n code`

- **Syntax:** `DIP code` (≡ `DIP 1 code`) or `DIP n code` with `0 ≤ n ≤ 1023`.
- **Typing:**
  - `DIP code`: protects the top element, runs `code` on the rest, then restores
    the top. `a : S ⟶ a : S'` where `code : S ⟶ S'`
    (`script_ir_translator.ml:3790`).
  - `DIP n code`: protects the top `n` elements and runs `code` on the remainder
    (`script_ir_translator.ml:3807`).
- **Semantics:** the protected element(s) are saved aside, `code` runs on the
  exposed sub-stack, and on completion the saved element(s) are pushed back on
  top (`script_interpreter.ml:1143`, `:1407`; restore at `:250`). `DIP 0 code`
  runs `code` on the full stack.
- **Errors:** stack too short for `n` → `Bad_stack` (typing, `:3830`). A
  `FAILWITH` reached at the end of `code` is allowed only if it is in tail
  position; otherwise `Fail_not_in_tail_position` (`:3806`/`:3823`). Wrong
  argument count → `Invalid_arity` (`:3841`).
- **Gas:** `DIP code` (≡ `DIP 1 code`) costs **10 milligas** (constant) to enter;
  `DIP n code` costs `4·n + 15` milligas to enter. Restoring the protected
  element(s) when `code` finishes charges an additional **10 milligas**
  (continuation cost). The body charges its own instructions. (See
  [§5](./05-gas-model.md) for derivation.)
- **Notes:** none.

## `FAILWITH`

- **Syntax:** `FAILWITH`.
- **Typing:** `FAILWITH : a : S ⟶ ⊥` — it never returns; the after-stack is the
  bottom type, so `FAILWITH` is only valid in **tail position** of a block. `a`
  must be **packable** with `allow_contract:false`
  (`script_ir_translator.ml:3845`). The instruction is recorded as a `Failed`
  judgement, which is why blocks ending in `FAILWITH` unify with any
  continuation stack.
- **Semantics:** aborts execution. The top value `a` is serialized (in the
  optimized Micheline form) and packaged into a `Reject` error carrying the
  failure location, the serialized value, and the trace
  (`script_interpreter.ml:419`). Nothing further executes; all effects
  accumulated so far in the operation are rolled back by the caller.
- **Errors:** raises `Reject` at runtime (see [`./06-errors.md`](./06-errors.md)).
  If gas runs out while serializing the value, the error is wrapped with
  `Cannot_serialize_failure`. At typing: non-packable value → typing error;
  non-tail position → `Fail_not_in_tail_position`. `FAILWITH` as the sole body of
  a `MAP` block → `Invalid_map_block_fail` (result element type cannot be
  inferred).
- **Gas:** **170 milligas** (constant) for the step, plus the cost of serializing
  the failure value (data-unparsing costs, see [§5](./05-gas-model.md) §C.7).
  (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** `FAILWITH` is the only intentional abort primitive; the
  client-level `FAIL` macro expands to `UNIT; FAILWITH`.

## `IF bt bf`

- **Syntax:** `IF bt bf` (two sequence branches).
- **Typing:** `IF bt bf : bool : S ⟶ S'`, where both `bt : S ⟶ S'` and
  `bf : S ⟶ S'` must elaborate to the **same** resulting stack
  (`script_ir_translator.ml:3608`, joined by `merge_branches`).
- **Semantics:** pops the boolean; if `true` runs `bt`, otherwise `bf`
  (`script_interpreter.ml:1119`).
- **Errors:** branches with differing result stacks → `Unmatched_branches`
  (typing). (A branch ending in `FAILWITH` unifies with the other.)
- **Gas:** **10 milligas** (constant) for the dispatch; each branch charges its
  own instructions. (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** none.

## `IF_NONE bt bf`

- **Syntax:** `IF_NONE bt bf`.
- **Typing:** `IF_NONE bt bf : option a : S ⟶ S'`, with `bt : S ⟶ S'` (the
  `None` branch, run on `S`) and `bf : a : S ⟶ S'` (the `Some` branch, with the
  unwrapped value on top) (`script_ir_translator.ml:3038`).
- **Semantics:** pops the option; on `None` runs `bt` with the remaining stack;
  on `Some v` runs `bf` with `v` pushed on top
  (`script_interpreter.ml:672`).
- **Errors:** differing branch result stacks → `Unmatched_branches`.
- **Gas:** **10 milligas** (constant) for the dispatch; each branch charges its
  own instructions. (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** note the **branch order**: the `None`/empty branch is first.

## `IF_LEFT bt bf`

- **Syntax:** `IF_LEFT bt bf`.
- **Typing:** `IF_LEFT bt bf : or a b : S ⟶ S'`, with `bt : a : S ⟶ S'` (the
  `L` branch) and `bf : b : S ⟶ S'` (the `R` branch)
  (`script_ir_translator.ml:3174`).
- **Semantics:** pops the union; on `L v` runs `bt` with `v` on top; on `R v`
  runs `bf` with `v` on top (`script_interpreter.ml:715`).
- **Errors:** differing branch result stacks → `Unmatched_branches`.
- **Gas:** **10 milligas** (constant) for the dispatch; each branch charges its
  own instructions. (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** none.

## `IF_CONS bt bf`

- **Syntax:** `IF_CONS bt bf`.
- **Typing:** `IF_CONS bt bf : list a : S ⟶ S'`, with `bt : a : list a : S ⟶ S'`
  (non-empty branch: head on top, tail below) and `bf : S ⟶ S'` (empty branch)
  (`script_ir_translator.ml:3215`).
- **Semantics:** inspects the top list; if non-empty it splits off the first
  element and runs `bt` with `head : tail : S`; if empty runs `bf` with `S`
  (`script_interpreter.ml:742`).
- **Errors:** differing branch result stacks → `Unmatched_branches`.
- **Gas:** **10 milligas** (constant) for the dispatch; each branch charges its
  own instructions. (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** the non-empty branch is first.

## `LOOP body`

- **Syntax:** `LOOP body`.
- **Typing:** `LOOP body : bool : S ⟶ S`, where `body : S ⟶ bool : S` (the body
  must reproduce a boolean on top of the same stack `S`)
  (`script_ir_translator.ml:3628`).
- **Semantics:** pops the boolean; while it is `true`, runs `body` (which leaves
  a fresh boolean on top), and repeats; when it is `false`, exits leaving `S`
  (`script_interpreter.ml:1137`; the loop test is at `:211`).
- **Errors:** body result stack ≠ `bool : S` → `Unmatched_branches` (typing).
  Loops can exhaust gas at runtime (`Operation_quota_exceeded` /
  `Gas_limit_too_high` accounting).
- **Gas:** the setup step charges **10 milligas** (constant); each iteration then
  charges **10 milligas** (the loop-test continuation cost) plus the body's
  instructions. (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** the initial boolean is consumed before the first body run.

## `LOOP_LEFT body`

- **Syntax:** `LOOP_LEFT body`.
- **Typing:** `LOOP_LEFT body : or a b : S ⟶ b : S`, where
  `body : a : S ⟶ or a b : S` (`script_ir_translator.ml:3667`).
- **Semantics:** inspects the top union; on `L v` runs `body` with `v : S`
  (which leaves a fresh `or a b` on top) and repeats; on `R v` exits with
  `v : S` (`script_interpreter.ml:1140`; test at `:203`).
- **Errors:** body result stack ≠ `or a b : S` → `Unmatched_branches` (typing);
  gas exhaustion at runtime.
- **Gas:** the setup step charges **10 milligas** (constant); each iteration then
  charges **10 milligas** (the loop-test continuation cost) plus the body. (See
  [§5](./05-gas-model.md) for derivation.)
- **Notes:** the classic tail-recursion-as-loop idiom: feed `L state` to
  continue, `R result` to stop.

## `MAP body`

`MAP` is overloaded over `list`, `map` and `option`. (`option` is included
here for completeness; the prompt's scope is list and map.)

- **Syntax:** `MAP body`.
- **Typing:**
  - over a list: `MAP body : list a : S ⟶ list b : S`, where
    `body : a : S ⟶ b : S` (`script_ir_translator.ml:3242`).
  - over a map: `MAP body : map k v : S ⟶ map k w : S`, where
    `body : pair k v : S ⟶ w : S`; keys are preserved, values are replaced by the
    body's result (`script_ir_translator.ml:3381`).
  - over an option: `MAP body : option a : S ⟶ option b : S`, where
    `body : a : S ⟶ b : S` (`script_ir_translator.ml:3011`).
  In every case `body` must leave the stack `S` below its single result
  unchanged.
- **Semantics:**
  - **list:** traverses elements in **list order** (front to back), running
    `body` on each element; the results are collected, in the same order, into a
    new list (`script_interpreter.ml:311`).
  - **map:** traverses key/value bindings in **ascending key order** (the
    comparable order of the key type), running `body` on each `(key, value)`
    pair; the body's result becomes the new value for that key, keys unchanged
    (`script_interpreter.ml:342`).
  - **option:** if `None`, leaves `None`; if `Some v`, runs `body` on `v` and
    rewraps the result in `Some` (`script_interpreter.ml:691`).
- **Errors:** body that does not leave `S` unchanged, or empty/ill-typed body
  result → `Invalid_map_body`; `FAILWITH`-only body → `Invalid_map_block_fail`
  (`script_ir_translator.ml:3037`/`:3279`/`:3416`).
- **Gas:** the head step charges a setup cost depending on the collection size
  `s` (number of elements/bindings); each element/binding then charges body-entry
  and body-exit continuation costs around the body's own instructions.
  - **list:** head setup **20 milligas** (constant). For a non-empty list, the
    first body-entry charges `30 + (r + ⌊r/2⌋ + ⌊r/4⌋ + ⌊r/16⌋)` milligas where
    `r` is the number of remaining input elements at that point; every subsequent
    body-entry charges **30 milligas**; each body-exit charges **10 milligas**.
  - **map:** head setup `8·s + ⌊s/2⌋ + 40` milligas. Each body-entry charges
    **10 milligas** when the map is empty, otherwise **80 milligas**; each
    body-exit charges the map-update cost `⌊w/4⌋ + ⌊w/5⌋ + 55` milligas, where
    `w = log2(s+1)·k` and `k` is the byte size of the key (here
    `log2 x = 1 + numbits x`, so `log2 0 = 1`).
  - **option:** **10 milligas** (constant), plus the body when the value is
    `Some`.
  (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** the value below the collection (`S`) is shared across all
  iterations; the body must not change it.

## `ITER body`

`ITER` is overloaded over `list`, `set` and `map`.

- **Syntax:** `ITER body`.
- **Typing:**
  - over a list: `ITER body : list a : S ⟶ S`, where `body : a : S ⟶ S`
    (`script_ir_translator.ml:3280`).
  - over a set: `ITER body : set a : S ⟶ S`, where `body : a : S ⟶ S`
    (`script_ir_translator.ml:3320`).
  - over a map: `ITER body : map k v : S ⟶ S`, where `body : pair k v : S ⟶ S`
    (`script_ir_translator.ml:3417`).
  In every case the body must return the stack to `S` (the same type it started
  with) so iterations compose.
- **Semantics:** runs `body` once per element/binding, threading the rest of the
  stack `S` through each iteration; produces no collection output (the body's
  side effects on `S` accumulate). Traversal order:
  - **list:** front-to-back list order (`script_interpreter.ml:324`).
  - **set:** **ascending** element order (the comparable order)
    (`script_interpreter.ml:333`).
  - **map:** **ascending** key order, presenting each binding as a `pair k v`
    (`script_interpreter.ml:353`; ordered like `MAP` over maps).
- **Errors:** body that does not return to `S` → `Invalid_iter_body`
  (`script_ir_translator.ml:3303` and analogues). A body consisting only of
  `FAILWITH` is allowed (the `Failed` judgement is threaded —
  `script_ir_translator.ml:3309`).
- **Gas:** the head step charges a setup cost depending on the collection size
  `s` (number of elements/bindings):
  - **list:** **20 milligas** (constant);
  - **set:** `7·s + ⌊s/2⌋ + ⌊s/8⌋ + 50` milligas;
  - **map:** `7·s + ⌊s/2⌋ + ⌊s/8⌋ + 50` milligas.
  Each iteration then charges **10 milligas** (the per-element continuation cost)
  plus the body's own instructions. (See [§5](./05-gas-model.md) for derivation.)
- **Notes:** `ITER` over an empty collection runs the body zero times and leaves
  `S`.

## `NEVER`

- **Syntax:** `NEVER`.
- **Typing:** `NEVER : never : S ⟶ ⊥` — like `FAILWITH`, it never returns and is
  recorded as a `Failed` judgement, so it unifies with any continuation
  (`script_ir_translator.ml:3852`).
- **Semantics:** the top element has type `never`, which has **no** values, so
  this code path is unreachable: no value can ever be presented to it
  (`script_interpreter.ml:1473`).
- **Errors:** none reachable at runtime (the input type is uninhabited).
- **Gas:** none observable (unreachable).
- **Notes:** used to discharge an `or`/`option` branch that is statically
  impossible (e.g. after consuming an entrypoint that produced a `never`).

## `STEPS_TO_QUOTA`

- **Syntax:** `STEPS_TO_QUOTA`.
- **Typing/status:** **Rejected unconditionally.** `STEPS_TO_QUOTA` is still a
  recognized primitive token (`michelson_v1_primitives.ml:129`, `:345`) so it
  parses, but elaboration **always** fails with
  `Deprecated_instruction I_STEPS_TO_QUOTA` regardless of stack or context
  (`script_ir_translator.ml:4453`). There is no runtime semantics; no contract
  using it can be typechecked.
- **Semantics:** none — it can never be elaborated to a runnable instruction.
- **Errors:** `Deprecated_instruction` at typing (see
  [`./06-errors.md`](./06-errors.md)).
- **Gas:** none.
- **Notes:** in much older protocols it pushed the remaining gas/step quota as a
  `nat`; it has been deprecated/removed and is now a hard typing error.

---

## Cross-references

- Typing notation, stack types, type properties (duplicable, packable,
  pushable): [`./03-type-system.md`](./03-type-system.md).
- Numeric-argument bounds (`parse_uint10`): [`./07-limits.md`](./07-limits.md) §8.
- Errors (`Reject`, `Bad_stack`, `Unmatched_branches`, `Invalid_map_body`,
  `Invalid_iter_body`, `Deprecated_instruction`, `Non_dupable_type`,
  `Pair_bad_argument`, `Unpair_bad_argument`, `Dup_n_bad_argument`,
  `Fail_not_in_tail_position`, `Invalid_arity`):
  [`./06-errors.md`](./06-errors.md).
- Gas cost names and numbers: [`./05-gas-model.md`](./05-gas-model.md).
- Lambdas as values, recursive lambdas under `PACK`/`UNPACK`:
  [`./02-data-model.md`](./02-data-model.md),
  [`./08-protocol-features.md`](./08-protocol-features.md).
