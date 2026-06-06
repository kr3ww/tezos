# Faithful port — algebraic constructors

**Result:** `Proved (3 files) ✔` — `NONE`/`SOME`/`NIL`/`CONS`/`LEFT`/`RIGHT`, real
bodies from `interpreter.rs`, surgically adapted (gas→trusted, `Rc`→`Box`,
`MichelsonList`→`Box` cons-list), proven `interpret_one ≡ step` vs the Octez spec
(`SOME / x:S => (Some x):S`, `CONS / x:{tl}:S => {x;tl}:S`, …).

Constructors build values via `Box::new` (allowed in logic), so this slice stays on
`Seq<Value>` direct (no `MVal` bridge needed — that was only for arithmetic).

The faithful port now covers **26 opcodes** across three slices, all real bodies +
Octez semantics:
- move (`Seq<Value>`): DROP DUP SWAP PUSH UNIT CAR CDR PAIR EQ NEQ LT GT LE GE
- arith (`MVal`): ADD SUB MUL NEG ABS COMPARE
- construct (`Seq<Value>`): NONE SOME NIL CONS LEFT RIGHT
