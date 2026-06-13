# MIR-EFFECT-CONFINE — spike findings

**Status: GREEN.** `Proved (6 files) ✔` — all 6 goal theories proved (each
`✔ (1)`), no `✘`, no admits, no `#[trusted]` anywhere in `src/lib.rs`. The
confinement theorem is a real discharged proof obligation.

```
cd /tmp/wt-mfv2/contrib/michelson-fv/mir-creusot-effectconfine-spike
eval $(opam env --switch=/home/saroupille/.local/share/creusot --set-switch)
export PATH=$PATH:$HOME/.cargo/bin:$HOME/.local/share/creusot/bin
timeout 3600 cargo creusot 2>&1 | tail -6
# → Proved (6 files) ✔
```

## The theorem

Durable state is modelled as `Seq<Int>` partitioned at boundary `bm`:
cells `[0, bm)` are the big-map region (`lazy_storage`-writable), cells
`[bm, len)` are every OTHER durable location. The `CtxTrait` durable-relevant
surface is the capability alphabet `Cap`:

- `Cap::Read` — the whole read-only + non-durable `&mut self` surface AND
  `try_dispatch_enshrined_view` (read-only verdict below): `step` returns the
  durable state unchanged.
- `Cap::LazyWrite { loc, val }` — the single durable-write method
  `lazy_storage`; `step` writes `val` at `loc` ONLY when `0 <= loc < bm`
  (typed big-map region), else no-op.

`run` is the generic stepper over a `Seq<Cap>` program.

**`lemma_confinement` (core):** for any program `prog` and any location
`i` with `bm <= i < len`, `run(d, bm, prog)[i] == d[i]`. The interpreter's
durable footprint ⊆ `[0, bm)`, the region written exclusively via
`lazy_storage`.

**`lemma_confinement_region` (corollary):**
`forall i. bm <= i < len ==> run(d,bm,prog)[i] == d[i]` — the universally
quantified form NAC consumes ("the durable subtree outside the contract's
big-map writes is untouched").

Supporting lemmas: `lemma_step_len`, `lemma_step_confined`, `lemma_run_len`.

## What it does / does NOT cover

- **Covers (capability-at-model-fidelity):** because the interpreter's only
  world-handle is `interpret(ctx: &mut impl CtxTrait)`, its durable footprint
  is bounded by `CtxTrait`'s durable-write surface *regardless of the
  interpreter body*. The proof shows: for ANY program over that alphabet, no
  durable location outside the big-map region is ever touched. A generic
  stepper suffices — the real interpreter body is not needed.
- **Does NOT cover (residual = MIR-UNIFY):** wiring this to the executable
  interpreter — that the real `interpret` body emits exactly a `Seq<Cap>` over
  the real `CtxTrait` impl, and that real `lazy_storage` writes land only in
  the typed big-map region of the real durable tree. Also, the capability
  *classification* (which method writes what) was done by reading the
  production trait + impls (file:line below); that step is human-checked, not
  machine-proved here.

## Does it discharge NAC A18.1?

**Yes, at capability grade (Michelson side).** A18 posits that a Michelson
contract's entire durable-relevant effect is the returned
`(storage', operations)` — the interpreter writes durable state through no
other channel. This spike proves exactly that bound over the only channel the
interpreter has (`CtxTrait`): the sole durable-write capability is
`lazy_storage` (big-map region), and confinement holds for any program. A18.1
moves from "posited on the Michelson side" to "discharged at capability/model
fidelity, residual = MIR-UNIFY wiring". The cross-runtime/EVM-side half of A18
remains NAC's (A7 snapshot) province.

## `try_dispatch_enshrined_view` verdict: READ-ONLY (no A18 hole)

Default trait impl (`context.rs:199`) returns `None` — no mutation.

Production impl (`mir_ctx.rs:404`) gates on `enshrined_synthetic_views` and
dispatches three TezosXGateway views:

- **`originOf`** (`mir_ctx.rs:521` → `enshrined_contracts.rs:1365`
  `dispatch_origin_of_get`) takes `host: &Host` **immutable** — pure registry
  origin-classification reads. No durable write.
- **`resolveAddress`** (`mir_ctx.rs:573` → `enshrined_contracts.rs:1400`
  `dispatch_resolve_address_get`) takes `host: &Host` **immutable** — alias
  reads + pure `compute_alias`. No durable write.
- **`staticcall_evm`** (`mir_ctx.rs:624` → `enshrined_contracts.rs:1622`
  `dispatch_staticcall_evm_get`) issues a cross-runtime HTTP **GET**
  (`http::Method::GET`, `enshrined_contracts.rs:1705`) via
  `registry.serve(host, journal, request)` (line 1728) and RETURNS the
  response body as `TypedValue::Bytes`. The `&mut host` / `&mut journal` it
  takes are for cross-runtime journal/EVM bookkeeping, NOT a write to the
  Michelson big-map durable subtree. Whatever the EVM target writes, and its
  atomicity, is governed by the NAC A7 snapshot/journal mechanism — that is
  the cross-runtime side of A18, not a Michelson durable-write channel that
  bypasses the returned `(storage', operations)`.

**Conclusion:** `try_dispatch_enshrined_view` adds NO Michelson durable-write
capability beyond `lazy_storage`. Modelled as `Cap::Read`. No hole in A18.1 on
the Michelson side.

## CtxTrait classification — prod file:line (branch `francoisthire/michelson-fv`)

`contrib/mir/src/context.rs`:
- Read-only `&self` (no durable mutation): `amount` 117, `balance` 119,
  `level` 121, `sender` 123, `source` 125, `min_block_time` 127, `chain_id`
  129, `self_address` 131, `voting_power` 133, `now` 135,
  `total_voting_power` 137, `operation_group_hash` 139.
- `&mut self`, NON-durable: `gas` (via `TypecheckingCtx`, line 73),
  `origination_counter` 141, `operation_counter` 143 (in-memory counters),
  `set_view_context` 172–187 (transient, frame-restored),
  `lookup_view_storage_balance` 163 (read), `lookup_entrypoints`/
  `big_map_get_type` (reads, `TypecheckingCtx` 75/82).
- **Durable-write surface (exactly one):** `lazy_storage` 145.
- Scrutinised: `try_dispatch_enshrined_view` 199 (read-only, verdict above).

Production `CtxTrait` impl for the kernel `Ctx`:
`etherlink/kernel_latest/tezos_execution/src/mir_ctx.rs` (enshrined dispatch
404; three `*_get` bodies in
`etherlink/kernel_latest/tezos_execution/src/enshrined_contracts.rs` at
1365 / 1400 / 1622).

**Note on branch:** the prompt specified branch `francoisthire/michelson-fv`;
the working checkout was on a newer branch (`mir-address-registry-no-ff`) that
adds `index_address` / `get_address_index` (a second `&mut self` durable-write
candidate — an address-registry `HashMap` insert). Per the mission spec, the
classification and proof target `francoisthire/michelson-fv`, where `CtxTrait`
ends at `try_dispatch_enshrined_view` and `lazy_storage` is the sole
durable-write method. If the campaign later moves to the registry branch, the
model gains a second writable region (`index_address` writes a registry
subtree, monotonic-append) and the alphabet/theorem extend by one `Cap`
variant + a second boundary; the proof structure is unchanged.

## Solver lesson

Clean first pass — the `mir-creusot-conservation-spike` pattern (a `Cap`
enum, a `#[logic]` per-step `step`, a `#[variant(prog.len())]` recursive `run`,
and induction lemmas `lemma_step_confined` → `lemma_confinement` over
`prog.subsequence(1, len)`) discharges on z3/cvc5/alt-ergo with no manual
`ext_eq` bridging, because everything stays in `Seq<Int>`/`Int` logic land and
`Seq::set`'s "other indices fixed" axiom is in scope. The universally
quantified corollary instantiates the pointwise theorem inside a
`proof_assert!{ forall i. ...; run(..)[i] == d[i] }` — all spec vars of the
instantiated lemma appear in the conclusion, so it goes through.

## CtxTrait durable-write classification — CERTIFIED (closes A18 residual (a))

The capability theorem assumes a method-by-method classification of
`CtxTrait`'s durable surface. Certified by reading the concrete impl
bodies (`contrib/mir/src/context.rs`, this branch) — not by signature:

| Method | line | body | durable-write verdict |
|---|---|---|---|
| `origination_counter(&mut)` | 426 | `self.origination_counter += 1` | NO — in-memory sequence counter |
| `operation_counter(&mut)` | 431 | `self.operation_counter += 1` | NO — in-memory sequence counter |
| `lazy_storage(&mut)` | 436 | `Box::new(&mut self.big_map_storage)` | **YES — the sole durable writer (big-maps)** |
| `lookup_view_storage_balance(&mut)` | 440 | reads views/storage/balances + `&mut self.gas` | NO — reads + gas only |
| `set_view_context(&mut)` | 472 | sets self_address/sender/amount/balance | NO — transient context (frame-restored, MIR-DRV-VIEW) |
| `gas(&mut)` | 355 | returns `&mut Gas` | NO — gas meter |
| `lookup_entrypoints` / `big_map_get_type` | 75/82 | lookups | NO — reads |
| `try_dispatch_enshrined_view` | `mir_ctx.rs:404` | originOf/resolveAddress immutable reads; staticcall_evm = HTTP GET | NO — read-only on Michelson durable state |
| amount/balance/level/sender/source/… | 117-139 | `&self` | NO — reads |

**Conclusion**: exactly ONE `CtxTrait` method mutates the Michelson
durable state — `lazy_storage` (big-maps). This is the A12-class review
that `lemma_confinement` is parameterized over; with it, A18 residual
(a) (the classification) is discharged. The remaining A18 residual is
(b): wiring the capability sequence to the executable `interpret`
(MIR-UNIFY).

**Drift**: on `mir-address-registry-no-ff`, `index_address` is a second
durable writer — re-run this classification + add a second region there.
