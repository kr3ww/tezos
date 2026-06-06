# Faithful port — arithmetic family

**Result:** `Proved (3 files) ✔` — `ADD`/`SUB`/`MUL`/`NEG`/`ABS`/`COMPARE`, real
handler bodies from `interpreter.rs` (the `Int`/`Nat` overloads), surgically adapted
(gas→trusted, `Rc`→`Box`, `BigInt`→`#[trusted] Mint`), proven `interpret_one ≡ step`
vs the **Octez Michelson spec** (`ADD / x:y:S => (x+y):S`, `NEG / x:S => (-x):S`,
`COMPARE / x:y:S => cmp:S`).

Arithmetic *constructs* an `Int`, so this slice carries the `MVal` value model
(`Int(Mint) → MInt(val)`) — the one surgical difference from the move-only faithful
slice. The bignum boundary is the bls recipe on the numeric leaf: `Mint::add/sub/
mul/neg/abs/compare` are `#[trusted]`, assumed to implement `Int` arithmetic
(satisfied by the real `num_bigint::BigInt`).

The faithful port now covers **20 opcodes** across two slices:
- move-only (`Seq<Value>` direct): `DROP` `DUP` `SWAP` `PUSH` `UNIT` `CAR` `CDR`
  `PAIR` `EQ` `NEQ` `LT` `GT` `LE` `GE`;
- construct/arith (`MVal` model): `ADD` `SUB` `MUL` `NEG` `ABS` `COMPARE`.

Both: real bodies + authoritative semantics. The per-opcode method is repeatable.
