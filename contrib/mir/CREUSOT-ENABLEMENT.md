# MIR-UNIFY enablement — making `mir` a Creusot target (WIP)

Groundwork for verifying the real interpreter under Creusot (the cross-runtime
NAC seam: discharging A18.b + A13 over the real `interpret`). **No kernel
behaviour is changed** — every change here is inert without the Creusot
toolchain.

## Changes (verification-only, `#[cfg(creusot)]`-gated / dev-dep)

- `Cargo.toml`: `+ creusot-std` (a verification dependency; its attributes
  compile to no-ops under plain `rustc`).
- `Cargo.lock`: `syn 2.0.69 -> 2.0.117` (build-tool bump; see blocker #1).
- `src/lib.rs`: `#[cfg(creusot)] extern crate creusot_std;` — links the logic
  prelude only when built with Creusot. Inert otherwise.

## Blockers found (probe 2026-06-14)

1. **`syn` version conflict — FIXED.** `creusot-std-proc` uses
   `syn::TypeParamBound::PreciseCapture` (syn > 2.0.69); `mir`'s tree pinned
   2.0.69. Fixed by `cargo update -p syn --precise 2.0.117`.
2. **`creusot_std` not linked — FIXED.** Added the `#[cfg(creusot)] extern
   crate`.
3. **Creusot ICE — OPEN (upstream).** `cargo creusot` now reaches `mir` and
   panics inside Creusot itself:
   `creusot/src/resolution.rs:159 — not implemented: Cannot handle builtin
   implementation of std::clone::Clone for (ast::Type, ast::Type)`.
   This is a Creusot resolution-pass limitation on cloning a tuple of a user
   enum — pervasive in a typechecker/interpreter (`EmptyBigMap(Type, Type)`,
   `TypesNotEqual(Type, Type)`, `big_map`/`context` lookups). It is **not** a
   `mir` bug and **not** a localized `#[trusted]` fix: it needs an upstream
   Creusot fix (handle tuple Clone in resolution) or pervasive trusted
   scaffolding across the type machinery.

## Conclusion

The dependency/toolchain blockers are removed; MIR-UNIFY proper is now gated on
a **Creusot tooling fix** (resolution of tuple Clone), then logic models for
the real `TypedValue`/`Type`, then annotating the 9.4k-line `interpret`. This
is genuine Creusot-side / team-scale work, not a spike. The model cores it
would discharge (A18.b, A13) are already proved in
`contrib/michelson-fv/mir-creusot-effectconfine-spike` and
`mir-creusot-failwith-spike`.
