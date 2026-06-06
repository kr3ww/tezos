# Integrated faithful interpreter — one `interpret_one`, package by package

**Status: 25 opcodes integrated, all green (`Proved (8 files) ✔`).**

ONE `interpret_one` over the real `TypedValue`, with **real handler bodies copied
from `contrib/mir/src/interpreter.rs`**, proven `interpret_one ≡ step` against the
Octez Michelson semantics, built up package by package.

## Packages (each: real bodies + Octez-anchored `step` + proof)
| # | Package | Opcodes |
|---|---|---|
| 1 | stack | `DROP` `DUP` `SWAP` |
| 2 | pairs | `CAR` `CDR` `PAIR` `UNPAIR` |
| 3 | constructors | `SOME` `NONE` `LEFT` `RIGHT` `NIL` `CONS` |
| 4 | arithmetic | `ADD` `SUB` `MUL` `NEG` `ABS` |
| 5 | comparison | `COMPARE` `EQ` `NEQ` `LT` `GT` `LE` `GE` |

## Production fidelity (each change flagged `// SURGERY:`)
- real `TypedValue` (subset), `Rc<Self>` → `Box<Self>` (positivity);
- `BigInt`/`BigUint` → `#[trusted]` `Mint` (`val: Int` + assumed arithmetic axioms);
- `ctx.gas().consume(..)?` → `#[trusted]` gas boundary;
- real `Stack<T>(Vec<T>)` (top = rightmost); `truncate`/`swap` (unspecced in
  creusot-std) wrapped as `#[trusted]` stack-method boundaries.
- handler bodies verbatim, e.g. `CAR`: `pop!(V::Pair, l, _r); stack.push(l);`;
  `PAIR`: `let l = pop_rc!(); let r = pop_rc!(); stack.push(new_pair(l, r));`;
  `ADD`: `let o1 = pop!(V::Int); let o2 = pop!(V::Int); push(V::Int(o1 + o2));`.

## Method (repeatable per package)
Value model `MVal` (bignum leaf → `Int`) unifies move + construct + arithmetic. Three
`model_stack` bridge lemmas (`push`/`subseq`/`get`) commute the model with the stack
rearrangements; each arm's proof is `model_stack((^stack)@) == step(op, model_stack(stack@))`
discharged by the bridges + the trusted leaf axioms. Adding a package = `Op` variants
+ `step`/`wf` arms (Octez) + real `interpret_one` arms + the bridge hints.

Remaining families (booleans, collections, crypto, domain, strings, control flow)
graft the same way; control flow additionally uses the proven trampoline/`dip_step`.
