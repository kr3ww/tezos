# Spike: zarith decoder round-trip (de-trusting the MIR serialiser)

**Result:** `Proved (61 files) ✔` — slice 1 (idealized) + slice 2a (byte level) +
slice 2b (signed, full first-byte asymmetry) + slice 2c (length-prefixed
strings/annotations, oversized-annotation) + slice 2d (nested Micheline) + slice 2e (variable
arity via cons-cells).

## Fidelity ladder (how realistic is what we prove?)

Each slice climbs one abstraction layer closer to the real `decode_int`:

| | unit read | continuation bit | sign / 6-bit first group | value reconstruction | linked to `fn decode_int` |
|---|---|---|---|---|---|
| **slice 1** (`crate`) | abstract base-128 groups | implicit | abstracted | computed | no |
| **slice 2a** (`mod bytes`) | **real bytes `[0,256)`** | **modelled (`b >= 128`)** | abstracted | computed | no |
| **slice 2b** (`mod signed`) | real bytes | modelled | **modelled (bit6 sign + low-6 + ±, negative-zero rule)** | computed | no |
| (Axis 2, todo) | — | — | — | — | **compiled link** |

At slice 2b the model is the full zarith integer: first byte = bit7 continuation,
bit6 sign, bits0-5 the low 6 magnitude bits; following bytes = 7-bit groups
(reused from slice 2a). The only abstractions left vs `decode_int` are the literal
`BitVec`/`BigInt::from_bytes_le` machinery (value computed directly) and the
**compiled link** (the model is hand-written `#[logic]`, not the extracted
`decode_int` — the same Axis-2 wall as the rest of the FV effort).

Faithful at every slice: the **root cause of non-canonical-zarith** (the missing
most-significant-group check) and the **round-trip property**.

### Creusot note (cross-module opacity)
`#[logic]` function bodies are **opaque across a module boundary**: inside
`mod signed`, imported `bytes::cont`/`value`/`framed`/`encode` do not unfold for
the solver, so even `cont(b) == (b >= 128)` needs an explicit accessor lemma
(`lemma_*_def`) to expose the definitional fact. Likewise `b = 128·[cont] +
64·[sgn] + b%64` is discharged by chaining single-modulus lemmas + a 4-way case
split, and sequence equalities (`push_front(s,x).tail() == s`) are provable in
logic context via small reconstruction lemmas (no exec `ext_eq` needed).

## Goal

First slice of replacing the `#[trusted]` opaque serialiser oracle (the reason
`UNPACK`/`PACK` are proven "wiring-only" and four real `UNPACK` bugs
slipped through) with a *defined* model, and proving the property a correct
serialiser must satisfy:

```text
    decode(b) = Some(v)   ==>   encode(v) = b          (canonical round-trip)
```

i.e. **no non-canonical encoding decodes successfully** — L1's canonicity
guarantee for the optimized binary format.

## What is proven (each slice)

* `theorem_roundtrip` — `canonical(s) ==> encode(value(s)) == s`. The **fixed**
  decoder (one that checks the most-significant group is non-zero) satisfies the
  round-trip law. Proven by induction, via `lemma_msd_pos` (non-zero MSD ⇒
  value ≥ 1) and `lemma_value_nonneg`.
* `theorem_prod_violates_roundtrip` — the **production** decoder (`decode_int`,
  no MSD check) accepts a non-canonical input, decodes it, yet `encode(value)`
  differs. The round-trip obligation is therefore *false* for the production
  decoder. **This is non-canonical-zarith (zarith non-canonical accept), surfaced as a failing
  proof goal** — concrete evidence that a serialiser round-trip lemma catches the
  bug class the opaque-oracle theorems are blind to.
  * slice 1 witness: `[5, 0]` (abstract groups), `encode(5) = [5]`.
  * slice 2a witness: **real bytes `[0x80, 0x00]`** — a continuation byte then a
    zero terminator, i.e. an over-long zarith encoding of `0`; `encode(0) = [0x00]`.
  * slice 2b witnesses: **two** real-byte non-canonical encodings of `0` —
    `[0x80, 0x00]` (over-long) **and `[0x40]`** (negative zero: sign bit set over a
    zero magnitude, a signed-specific canonicity violation); `encode(0) = [0x00]`.

## Follow-ups

* **Slice 1.1** — encoder soundness `value(encode_pos(n)) == n` (decoder
  *completeness*: encode/decode are mutual inverses). Now known to be reachable in
  logic context: the sequence-extensionality fact `push_front(s,x).tail() == s`
  *does* prove as a plain `#[logic]` lemma (used throughout slice 2b) — no exec
  `ext_eq` needed. Low-priority: not required for the decoder-bug-catching property.
* **Slice 2c** ✓ (`mod lenpfx`) — length-prefixed strings/bytes + annotations.
  Two properties: (1) `theorem_lenpfx_roundtrip` — a decoded blob re-encodes to
  itself (the declared length pins the content; no trailing, no mismatch); (2)
  `theorem_h0251` — for any printable 256-byte annotation content, the production
  decoder accepts `[len=256] ++ c` while the fixed decoder (the `<= 255` guard)
  and L1 reject it. This is **oversized-annotation**: a length *bound*, not a round-trip, so it
  is framed as a well-formedness invariant + a (non-vacuous, parametric) witness.
  Abstracts the 4-byte big-endian prefix into a single length cell and the
  annotation grammar into the printable-ASCII charset (`validate_str`). Note: that
  *255 is the correct bound* is an L1 differential (cited from
  `micheline_encoding.ml`), not provable MIR-internally.
* **Slice 2d** ✓ (`mod tree`) — nested Micheline. `theorem_tree_roundtrip`:
  `fits(fuel, m) ==> dec(fuel, enc(fuel, m) ++ rest) == Some((m, rest))` — decoding
  the encoding of a value tree recovers the tree and the exact remainder, proven by
  induction (the per-node round-trip lifted over the whole structure). Modelled as
  binary `Pair` nodes (Michelson's core recursive constructor); the variable-arity
  argument list is the remaining refinement. Encoder/decoder/proof are fuel-bounded
  (this Creusot build has no `WellFounded` derive for recursive enums, so recursion
  is on an Int fuel mirroring tree depth; `fits` = the tree fits in `fuel`).
* **Slice 2e** ✓ (`mod arity`) — variable arity. `theorem_roundtrip` over
  `Mich = Leaf | Nil | Pair`, where an n-ary node is a right-nested cons-list
  `Pair(c1, Pair(c2, … Pair(cn, Nil)))` — exactly how Micheline encodes a Seq/App.
  This Creusot build **rejects mutual recursion** between logic functions, so the
  value/list split is expressed with a single recursive type + single recursion
  (no mutual `dec`/`dec_list`). Arbitrary arity, same fuel-bounded proof.
* **Remaining** — the **Axis-2 compiled link**: relate these `#[logic]` models to
  the extracted `decode_int`. This is the shared structural-transfer wall — until
  it is closed, the proofs are about a faithful *replica* of the algorithm, not
  the shipping binary.

## Creusot-build limitations hit (this version)
* No `#[derive(WellFounded)]` for recursive enums → structural variants on custom
  ADTs are unavailable; recurse on an **Int fuel** mirroring depth instead.
* **No mutual recursion** between logic functions → unify into one recursive type
  + one function (defunctionalisation / cons-cells), as the driver spikes do.
* **Over-strict cases** (over-strict-address-charset, MIR rejects what L1 accepts) are *not* caught by
  round-trip (it constrains what you accept, not what you should) — that needs a
  differential against an L1 reference decoder.

## How to verify

```sh
cd mir-creusot-decode-roundtrip-spike && cargo creusot   # -> Proved (9 files) ✔
```
