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
3. **Creusot ICE — FIXED upstream (2026-06-15).** `cargo creusot` reached `mir`
   and panicked inside Creusot itself:
   `creusot/src/resolution.rs:159 — not implemented: Cannot handle builtin
   implementation of std::clone::Clone for (ast::Type, ast::Type)` (the
   resolution pass `unimplemented!`'d on *any* compiler-synthesized builtin trait
   impl, and rustc synthesizes tuple `Clone`). Fixed with a one-line sound patch:
   builtin impls we don't model specifically resolve to
   `TraitResolved::UnknownFound` (opaque — loses precision, never correctness),
   mirroring the `Dynamic` arm already there. Validated (ICE→Proved repro, no
   regression); installed to the active toolchain. Worth upstreaming.
4. **Recursive types under slice/`Rc` — 1 of 3 CLEARED (2026-06-15), 2 remain.**
   Past the ICE, `cargo creusot` reports `error: Illegal recursive type` for
   exactly **3 AST types** (Creusot's `forbid_recursion` rejects recursion under
   a slice / custom non-positive indirection):
   - **`Type`** — recurses under `PairBox<Type>` / `SingleBox<Type>` (custom
     indirection structs). **CLEARED**: both are strictly positive in `T` (owned
     `Option<Rc<(T,T)>>` / `Option<Rc<T>>`), so
     `#[cfg_attr(creusot, creusot_std::macros::trusted(positive(T)))]` on each
     declares it. **Zero blast radius** (they are already the field types) and
     inert under plain rustc (`cargo check` passes). Done in `src/ast.rs`.
   - **`Micheline`** — recurses under `&'a [Micheline]` (`App`, `Seq`). Needs a
     positive+opaque slice newtype `Slice<'a,T>(&'a [T])` interposed in the field
     type — **~126 construction sites** to update. Not done (team-scale).
   - **`Instruction`** — recurses under `Lambda.code: Rc<[Instruction]>`
     (`michelson_lambda.rs:23,34`). Needs an `RcSlice<T>(Rc<[T]>)` positive
     newtype — **~47 Lambda construction/match sites** + interpreter-frame
     ripples. Not done (team-scale). NB: `Instruction`'s own `Vec<Self>` fields
     (`If`/`Loop`/`Dip`) are **accepted** as-is (Creusot allows `Vec<Self>`
     recursion; only slices / `Rc<[Self]>` are rejected).

   The slice-newtype recipe is proven on the exact shapes (`Proved ✔`,
   `/tmp/t-pos-ref` for `&[Self]`, `/tmp/t-pos-rc` for `Rc<[Self]>`), so the
   remaining two are a representation-preserving refactor, not a wall.

### Build friction

`build.rs` runs lalrpop's `.process()`, which recursively walks the crate dir
**including `target/creusot/debug/deps/`** and `.unwrap()`s; under `cargo
creusot` rustc churns temp `.rmeta` files there, so the walk occasionally races
on a vanishing temp file and panics. Flaky, not a wall — re-run, or scope
lalrpop to `src/`.

## Conclusion

The toolchain blockers are removed (syn, linkage, the resolution ICE via a sound
Creusot patch) and the recursive-type wall has a **proven recipe, demonstrated
in-tree** (`Type` cleared on the real crate, production-safe). MIR-UNIFY proper
is now gated on **application work**: the slice-newtype interposition for
`Micheline` (~126 sites) and `Lambda.code` (~47 sites), then logic models for
the real `TypedValue`/`Type`, then annotating the 9.4k-line `interpret`. Genuine
team-scale work, not a spike. The model cores it would discharge (A18.b, A13)
are already proved in `contrib/michelson-fv/mir-creusot-effectconfine-spike` and
`mir-creusot-failwith-spike`.
