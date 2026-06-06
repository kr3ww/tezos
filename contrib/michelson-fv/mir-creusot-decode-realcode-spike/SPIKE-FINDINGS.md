# Spike: Axis-2 probe (Step A) — a Creusot spec on the REAL `validate_ann`

**Result:** `Proved (validate_ann.coma) ✔`, **non-vacuous** (0 "impossible
precondition" warnings).

## What this is

The first attempt at the **Axis-2 compiled link**: instead of an abstract
`#[logic]` model, put a Creusot spec on the **verbatim body** of the real
`serializer/decode.rs:validate_ann` and discharge it. The proven property is the
**oversized-annotation** bound:

```text
    validate_ann(bytes) = Ok(_)   ==>   bytes.len() <= 255
```

i.e. the decoder never accepts an over-long annotation (the bug L1 rejects). The
function body is copied character-for-character from the shipping code; the audit
obligation is "the marked body == shipping body, modulo the patch notes below".

## Decision-gate findings (the real deliverable)

Putting actual shipping Rust through `creusot-rustc` revealed exactly where the
walls are. **Everything translated EXCEPT byte-slice constructs and contractless
stdlib calls.**

| Real construct | Creusot reaction | Severity | Patch |
| --- | --- | --- | --- |
| slice rest-pattern `[h, x, rest @ ..]` | **ICE** (`Unsupported projection Subslice`) | 🔴 compiler crash | rewrite to length + index checks |
| byte-string literal **pattern** `match b { b"@%" => }` | **ICE** (`ConstantIndex`) | 🔴 compiler crash | byte-by-byte comparison |
| byte-string literal **constant** `b == b"@%"` | `Unsupported constant &[u8;2]` | 🟠 graceful error | spell out byte-by-byte |
| `iter().all`, `Result::map`/`map_err`, `from_utf8_unchecked` | "contractless external → `requires false`" → **vacuous proof** | 🟠 silent vacuity | wrap in `#[trusted]` (gives `requires(true)`) |

Translated **with no change**: the `if bytes.len() > 255` guard, scalar/`char`
byte literals (`b'@'`), `usize` indexing `bytes[i]`, `matches!` on `u8`, the
control flow, and the `Result` match. So the *non-pattern* machinery (loops,
closures bodies, control flow, `Result`) is digested as-is.

## The patch-set this required (audited, behaviour-equivalent)

1. The `match bytes { … }` grammar check → `if`/`==`/indexing (the slice patterns
   ICE the compiler). 1:1 with the original arms.
2. Four stdlib/`unsafe` externals → thin `#[trusted]` wrappers (`all_ann_chars_from`,
   `as_str_unchecked`) + a `match` in place of `.map().map_err()`. Without these the
   proof is **vacuous** (their missing contracts inject `requires false`).

## Verdict

**Axis-2 on `decode.rs` is bounded engineering, not open research — gated on a
systematic "de-slice-pattern + trusted-boundary" pass.** Two qualifiers:

* The slice-pattern walls **ICE the compiler** (worse than a clean error): every
  `match` on `&[u8]` in the serializer must be hunted down and rewritten. The MIR
  serializer matches on bytes pervasively, so this is a real, recurring patch
  burden (mechanical, but must be exhaustive).
* Contractless stdlib externals silently make proofs **vacuous**; every one needs
  a trusted boundary (and an audit that the boundary is faithful). Good news: this
  is the expected "trusted-leaf" work, and the count is small per function.

What did NOT bite here (encouraging for the `decode_micheline` capstone): the
control flow, loops, closures and `Result` handling all translated. The work-list
loop should therefore not hit the *pattern* walls — its difficulty is the loop
invariant, not the translation.

## How to verify

```sh
cd mir-creusot-decode-realcode-spike && cargo creusot   # -> Proved (validate_ann.coma) ✔, 0 vacuity warnings
```
