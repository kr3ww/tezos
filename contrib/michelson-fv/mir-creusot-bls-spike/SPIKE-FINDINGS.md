# Creusot spike — axiomatising `bls` (the crypto/FFI boundary)

**Date:** 2026-06-02
**Goal:** show how to **axiomatise** MIR's `bls` module under Creusot — its ops
are `unsafe { blst_… }` C-FFI calls, which we must trust, not verify.

**Verdict:** `Proved (2 files) ✔`. The recipe works: an opaque `Fr`, a
`#[trusted]` FFI op with an assumed `#[ensures]` (the axiom), and verified client
code relying only on it.

## The recipe (3 steps)

```rust
// 1. opaque type, exactly like bls::Fr(blst_fr)
pub struct Fr([u64; 4]);

// 2. trusted ABSTRACT model — the mathematical value we reason about
impl DeepModel for Fr {
    type DeepModelTy = Int;
    #[logic(opaque)] fn deep_model(self) -> Int { dead }   // abstract, no body
}

// 3. each FFI op: #[trusted] (body NOT analysed -> unsafe blst is fine)
//    + the #[ensures] you ASSUME == the axiom
impl Fr {
    #[trusted]
    #[ensures(result.deep_model() == self.deep_model() + rhs.deep_model())]
    pub fn add(&self, rhs: &Fr) -> Fr {
        let res = unsafe { blst_fr_add(self.0, rhs.0) };   // real: blst FFI
        Fr(res)
    }
}
```

Verified client code then uses the axiom with **no further trust**:
```rust
#[ensures(result.deep_model() == a.deep_model() + b.deep_model() + b.deep_model())]
pub fn add_b_twice(a: &Fr, b: &Fr) -> Fr { a.add(b).add(b) }   // PROVEN
```

## Why each piece
- **`#[trusted]`** tells Creusot to skip the body — so the `unsafe`/`extern`
  blst FFI is never analysed (it cannot be, and is the trust boundary anyway).
- **opaque `DeepModel`** (`#[logic(opaque)]` / `dead`) gives the type an abstract
  mathematical value without a definition — you reason about `Fr` as an `Int`
  (here a simplification; a faithful model is `Z mod p`).
- **`#[ensures]` on the trusted op** is the **axiom**: it is *assumed*, not
  checked. Choosing these specs is choosing the crypto assumptions (associativity,
  the pairing equation, hash collision-resistance as an uninterpreted predicate,
  …). They land in the TCB explicitly and auditably — exactly the PDF's
  "crypto/bignum: opaque, axiomatised, in the TCB by assumption".

## How this scales to the real `bls`
Mark every public fn in `src/bls.rs` / `src/bls/*.rs` (`Fr`/`G1`/`G2`/pairing
add, mul, neg, `from_bytes`, `to_bytes`, `pairing_check`, …) `#[trusted]`, give
`Fr`/`G1`/`G2` opaque `DeepModel`s, and attach the field/group/pairing axioms you
are willing to assume. The same recipe handles **`BigInt`/`BigUint`** (model
`DeepModel = Int`, trusted arithmetic) and the **host context** (`CtxTrait`
methods trusted/abstract). This is the boundary that lets the *rest* of the
interpreter be verified.

## Reproduce
```bash
cd contrib/mir-creusot-bls-spike
eval $(opam env --switch=$HOME/.local/share/creusot --set-switch)
cargo creusot      # Proved (2 files) ✔
```
