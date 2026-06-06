# Michelson (MIR) formal-verification spikes

Formal verification of the **MIR Michelson interpreter and serialiser** (Rust),
using [Creusot](https://github.com/creusot-rs/creusot) → Why3 → SMT (Z3, Alt-Ergo,
CVC5/CVC4). The goal is *deductive* verification of the real interpreter logic: not
a model in a proof assistant, but specs attached to Rust, discharged automatically.

**Rendered report (overview, methodology, fidelity dashboard, decoder story):**
[`michelson-verification-report.html`](./michelson-verification-report.html) — a
self-contained HTML page, open it in a browser.

> **Status — honest framing.** This is a *feasibility + method* demonstration. Every
> structural difficulty of verifying the interpreter has a proven recipe; the decoder
> is de-trusted end to end on patch-set types. What is verified is a faithful **model
> / patched copy**, not yet the shipping binary — the gap (the "Axis-2" compiled link)
> is measured in the report. No proof uses `#[trusted]` on the function under test
> unless explicitly noted, and "no `admit`" is literally true.

---

## What is proven

### The interpreter
- **109/109 instruction variants** have a proven exemplar (`interpret_one ≡ step`).
- **25 opcodes** proven *residual-0* on the real `TypedValue` with real bodies copied
  verbatim (`mir-creusot-integrated-spike`).
- **The full production driver: 12/12 `InterpFrame` work-list frames** proven
  `run ≡ denote_frames` — the entire defunctionalised control machine, not just the
  recursive semantics (`mir-creusot-worklist-*-spike`).

### The serialiser / decoder (de-trusting the `UNPACK` oracle)
The empirical `UNPACK` bugs lived inside the *trusted* serialiser oracle, where the
per-opcode theorems are blind. These spikes replace that oracle with defined,
verified decoders:

| Spike | What it proves |
| --- | --- |
| `mir-creusot-decode-roundtrip-spike` | the **canonical round-trip** `decode(b)=Some(v) ⟹ encode(v)=b` up a fidelity ladder: idealized → real bytes → signed zarith → length-prefixed strings/annotations → nested Micheline → variable arity (6 "slices", 61 proof files). Two real decoder bugs — both fixed on master — surface as *falsified obligations on real bytes* (see below). |
| `mir-creusot-decode-realcode-spike` | the annotation length bound on the **verbatim real `validate_ann`** body (the first compiled-code link). |
| `mir-creusot-decode-int-spike` | **totality** (panic-free + terminating) of the **real `decode_int` loop** (bitvec/bignum as trusted leaves). |
| `mir-creusot-decode-worklist-spike` | **totality** of the iterative traversal (the no-stack-overflow architecture). |
| `mir-creusot-decode-worklist-equiv-spike` | **work-list ≡ recursive descent** (logic equivalence; the correctness of the rewrite that replaced recursion). |
| `mir-creusot-decode-wl-exec-spike` | the **executable** `Vec<Frame>` decoder is *total* **and** *refines the recursive spec* — the deepest end-to-end result. |

The two bug classes the round-trip catches — **non-canonical zarith encodings** and
**oversized (> 255-byte) annotations** — are both already **fixed on master**
(*reject non-canonical zarith encodings in UNPACK*; *reject annotations longer than
255 bytes on decode*). These spikes are a *method* demonstration: the FV property
provably **discriminates** the buggy behaviour from the fixed one — i.e. it would
have caught the bug. The over-strict address-charset case (the decoder rejecting
input L1 accepts) is *not* catchable by a round-trip and needs a differential
against an L1 reference decoder.

The real code these mirror lives in this same tree at
[`../mir/src/serializer/decode.rs`](../mir/src/serializer/decode.rs) and
[`../mir/src/interpreter.rs`](../mir/src/interpreter.rs).

Each spike has a `SPIKE-FINDINGS.md` with its precise statement, what is modelled vs
abstracted, and how it was closed.

---

## Layout

```
michelson-fv/
├── README.md                              ← this file
├── michelson-verification-report.html     ← the rendered report (source)
├── VERIFICATION-SPIKES-SUMMARY.md         ← technical summary across all spikes
└── mir-creusot-*-spike/                    ← 60 self-contained Creusot crates
    ├── Cargo.toml
    ├── why3find.json                       ← prover config
    ├── src/lib.rs                          ← the spec'd Rust + proofs
    └── SPIKE-FINDINGS.md                   ← per-spike result & notes
```

Each crate is **standalone** (`[workspace]` empty, no path deps between spikes).

---

## Build & run the proofs

### Prerequisites (one-time)
These spikes are discharged by **Creusot**, which is not on crates.io as used here —
`creusot-std` is redirected to a local checkout. You need:

1. **Creusot toolchain** — install from <https://github.com/creusot-rs/creusot>
   (provides the `cargo creusot` subcommand, a pinned Rust nightly, and `why3find`).
2. **SMT provers** on `PATH`: `z3`, `alt-ergo`, `cvc5` (and optionally `cvc4`) — see
   each `why3find.json` for the exact provers/versions used.
3. **The `creusot-std` patch.** Each `Cargo.toml` depends on `creusot-std = "0.12.0-dev"`,
   resolved via a global `[patch.crates-io]` in your `~/.cargo/config.toml` pointing at
   your local Creusot checkout, e.g.:
   ```toml
   [patch.crates-io]
   creusot-std = { path = "/path/to/creusot/creusot-std" }
   ```
   `cargo creusot config` can set this up for you.

### Verify one spike
```sh
cd mir-creusot-decode-wl-exec-spike
cargo creusot          # translates the Rust to Why3 and discharges all VCs
```
Success prints `Proved (N files) ✔` with no `✘` / "unproved file". A run takes
~30–90 s (first build longer). `cargo creusot clean` removes stale `verif/` files.

### Verify everything
```sh
for d in mir-creusot-*-spike; do ( echo "== $d =="; cd "$d" && cargo creusot 2>&1 | tail -1 ); done
```

---

## How to read the spec

- **Per-opcode / per-decoder semantics** — read the `#[logic]` definitions and the
  `#[requires]`/`#[ensures]` contracts in each `src/lib.rs`. They are the spec.
- **What each spike establishes (in prose)** — its `SPIKE-FINDINGS.md`.
- **The whole story** — `VERIFICATION-SPIKES-SUMMARY.md` and the rendered
  [report](./michelson-verification-report.html) (methodology, why we recopy the
  interpreter, the driver 12/12, the fidelity dashboard, the decoder de-trusting,
  and the next steps).

---

## Scope & caveats

- **Model vs binary.** Theorems hold on a faithful model / patched copy of the
  interpreter. Closing the compiled link to the shipping binary (real
  `Arena`/lifetimes/`SmallVec`, one unified driver over the real AST) is the remaining
  engineering — see the report's *Scope & next steps*.
- **Trusted leaves.** Irreducible boundaries are axiomatised honestly: the bignum
  (`num-bigint`), crypto primitives, host/context calls, and (in the decoder totality
  spikes) the `bitvec`/`num-bigint` operations. These are documented per spike.
- **Creusot-build limitations encountered** (this toolchain version): no
  `#[derive(WellFounded)]` for recursive enums (recurse on an `Int` fuel instead); no
  mutual recursion between logic functions (unify into one recursive type); byte
  slice-patterns ICE the translator (rewrite to indexing — an audited patch).
