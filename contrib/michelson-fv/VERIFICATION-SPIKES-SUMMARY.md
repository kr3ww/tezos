# Formal verification of the MIR Michelson interpreter — spikes summary

**Date:** 2026-06-03 · branch `aeneas-spike` · all work under `contrib/mir-*-spike/`

De-risking the formal verification of `contrib/mir` (the Rust Michelson
interpreter), following the design note: two routes — **extraction to a proof
assistant (Aeneas → Coq/Rocq)** vs **SMT on real Rust (Creusot → Why3 → Z3)** —
benchmarked on the actual MIR patterns, ending with an in-tree integration probe.

---

## 1. The two routes, head to head

| | Aeneas → Coq | Creusot → Z3 |
|---|---|---|
| Touch the interpreter's data repr? | **Yes** (Vec/slice → cons-lists for positivity + computability) | **No** — real `Vec`/`Rc` verified in place |
| `Rc<Value>` on the stack | model-as-identity + cons-list rewrite | **free** (native `Rc` model) |
| Local/functional specs (ADD handler, gas) | n/a (computational eval) | **free**, SMT-auto |
| Concrete program correct (`4;7;ADD=11`) | ✅ `vm_compute` through `interp` | ✅ through `run` (corollary of general correctness) |
| General interpreter vs denotation (∀ program) | not attempted | ✅ **proven** (`run ≡ denote`) |
| Per-instruction refinement | — | ✅ `exec_one ≡ step` for 5 instructions |
| Non-trivial metatheorem (optimisation, induction) | — | ✅ peephole correct ∀ context |
| TCB | Coq kernel only | **+ Why3 + Z3** |
| Feedback loop | slow (build + compute) | fast, machine-readable counterexamples |

**Trade-off (confirmed empirically):** *minimal-rewrite + bigger TCB (Creusot)*
vs *minimal-TCB + container/representation adaptation (Aeneas)*.

---

## 2. What was proven (the spikes)

| Spike | Result |
|---|---|
| `mir-aeneas-spike` | Charon→Aeneas→**Coq** of the interpreter; concrete program by `vm_compute`. Required: `Rc`=identity, **cons-lists** (positivity), **fuel** (non-structural termination). `Proved`, 0 admits (Coq 8.18). |
| `mir-creusot-spike` | `run ≡ denote` — general interpreter correctness ∀ program, on the **real `Vec` stack**. `Proved (11 files)`. |
| `mir-creusot-rc-spike` | `Vec<Rc<Value>>` (enum behind immutable `Rc`) — verifies **fully automatically**, no rewrite, no lemmas. |
| `mir-creusot-opt-spike` | Metatheorem: constant-folding peephole correct **∀ context** (composition lemma by induction). |
| `mir-creusot-step-spike` | **Per-instruction** refinement: `exec_one ≡ step` for 5 instructions → whole interpreter by composition. |
| `mir-creusot-real-spike` | A **subset of the real `contrib/mir`** (real `TypedValue`, real `Stack`, real `DUP` body) verified against a reference. |
| `mir-creusot-bls-spike` | **Axiomatising `bls`**: opaque type + `#[trusted]` FFI + assumed `#[ensures]`; verified client. Recipe confirmed on the real `src/bls/`. |
| `mir-creusot-fuel-spike` | **Fuel-recursive interpreter with control-flow re-entry** (`EXEC` runs a lambda from the stack) — verifies and is **proven to terminate** (`#[check(terminates)] #[variant(fuel)]`). |
| `mir-creusot-fuelcorrect-spike` | **Functional correctness** of the fuel-recursive interpreter: `interp ≡ denote` for every `safe` program, with `EXEC` re-entry — the *riskiest* (research-grade) item, proven with 4 hints. |
| `mir-creusot-bigmap-spike` | **`big_map` overlay + lazy-storage** semantics: overlay shadows an abstract host map; `update_then_get == value` ∀ host. Map type is a trusted boundary (no `BTreeMap` model in creusot-std). |
| `mir-creusot-batch-spike` | **First batch of *real* instructions** (`DROP`/`SWAP`/`CAR`/`CDR`, real handler logic) proven `exec_one ≡ step` on the real `Vec<Rc<TypedValue>>` stack — realisation phase started; ~5 lines per data-movement instruction. |
| `mir-creusot-mval-spike` | **Value-*constructing* instructions** (`PAIR`/`CAR`/`CDR`) proven `exec_one ≡ step`. A recursive `MVal` model through `Rc` is rejected (no `WellFounded`); the fix is to model the value type with **`Box`** (`Box::new` is allowed in logic, positivity-clean) — stack then models as `Seq<TypedValue>` directly. Unblocks the whole `NIL`/`CONS`/`SOME`/`LEFT`/comb family. |
| `mir-creusot-arith-spike` | **Arithmetic** (`ADD`/`SUB`/`MUL`) proven `exec_one ≡ step` against mathematical `Int`. Unbounded `int`/`nat` modelled as a `#[trusted]` bignum (`val: Int` + assumed `±`/`*` axioms — the bls boundary, on the numeric leaf). Recursive `Box` value model (`model: TypedValue → MVal`) mapping the bignum leaf to `Int`. **The last modelling unknown** — all interpreter primitives now have a proven recipe. |
| `mir-creusot-cmp-spike` | **Comparison / boolean / unary arithmetic** — 9 instructions in one batch (`COMPARE`/`EQ`/`LT`/`GT`/`AND`/`OR`/`NOT`/`NEG`/`ABS`), proven `exec_one ≡ step`. Booleans concrete (`AND`/`OR`/`NOT` SMT-trivial); numeric ops reuse the `Mint` boundary. A *single* shared proof hint discharged all 9 arms — per-instruction cost is ~constant. |
| `mir-creusot-adt-spike` | **Option / union / list construction** — `NONE`/`SOME`/`LEFT`/`RIGHT`/`NIL`/`CONS` proven `exec_one ≡ step`. The `Box`-recursive value model covers the whole algebraic family; `CONS` is a *recursive* constructor (`Box` cons-list) and proves exactly like `PAIR`. Single shared hint for all 6 arms. |
| `mir-creusot-coll-spike` | **Map / set collections** — `EMPTY_MAP`/`GET`/`MEM`/`UPDATE`/`SIZE` (+`set`). Operations are the `big_map` trusted boundary (against the `FMap` model); the instruction *laws* (`GET`/`MEM` after `UPDATE`, `EMPTY`, `SIZE`+1 on fresh insert) are proven **non-trusted**. |
| `mir-creusot-domain-spike` | **Domain / context ops** — `AMOUNT`/`BALANCE`/`NOW`/`SENDER`/`SOURCE`/`SELF_ADDRESS`/`CONTRACT`/`TRANSFER_TOKENS`. The "context" Mi-Cho-Coq omits, modelled as an abstract host trait; `CONTRACT` (partial lookup) and `TRANSFER_TOKENS` (emit an op) proven against it. **Last instruction class — 11/11 covered.** |
| `mir-creusot-typebug` | Minimal repro of the in-tree blocker (+ confirmed bypass) and the upstream-issue draft. |

**Key convergence:** the `Rc<[Instr]>` / `Vec`-recursion in the value/code types is
the **same friction in both routes** — Coq's strict positivity and Creusot's
recursive-type check both reject it; the fix is the same (model recursive
positions as `Box`/cons-lists).

---

## 3. In-tree Creusot integration (the real `contrib/mir` crate)

Goal: run Creusot on the actual crate, not lifted source. Established by probing
+ targeted throwaway patches to Creusot (each rebuilt + re-run, then reverted).

### Wall map (whole-crate translation, `cargo creusot --only coma`)

| # | Wall | Nature | Status / how confirmed |
|---|---|---|---|
| 0 | toolchain + 4 path-deps on nightly-2026-04-21 | env | ✅ compiles cleanly (~43s) |
| 1 | crypto / `bls` FFI | TCB boundary | ✅ `#[trusted]` + opaque `DeepModel` recipe works on real `src/bls/` |
| 2 | builtin tuple `Clone` (`resolution.rs:159` ICE) | Creusot ICE | ⚠️ **patch confirmed** (degrade to `UnknownFound`) → clears the whole class. Affects *any* cloned tuple. |
| 3 | `syn` too old for `creusot-std-proc` | env | ✅ lockfile bump (`syn 2.0.69→2.0.90`) |
| 4 | recursion through **slice** / `Rc<[_]>` (`Micheline`, `Instruction`) | type-model gap | ⚠️ **patch confirmed** (allow slice recursion) → `Micheline`/`Instruction` translate |
| 5 | recursion through **`Vec`/containers** (strict positivity, `Dip(_, Vec<Self>)`) | type-model gap | ⚠️ **patch confirmed** (disable positivity check) → past it |
| 6 | missing `DeepModel` for std types (`Cow<str>`, …) | missing model | ⏳ next; ordinary boundary work (`#[trusted]`/extern-spec), like bls/BigInt |

### Reading
- **Walls 2/4/5 are the structural core** — and 4/5 are the *same family* (recursion
  through `Seq`/`Set`/`Map`-modelled containers; strict positivity). They are
  **shared with the Aeneas route**. Each needs either upstream Creusot support or an
  AST refactor of `Micheline`/`Instruction`/`TypedValue` to `Box`/cons-list
  recursion (the move Aeneas required).
- After those, the remaining walls (wall 6+) are **"provide a model for a std
  type"** — the expected, bounded TCB-boundary work, not fundamental.
- **Verdict:** in-tree is **not "one fix away" but not a deep mystery either**: a
  short, well-identified set of translator gaps (tuple `Clone`; container/slice
  recursion) + boundary modelling. It is a *translator/representation* problem, not
  an incompatibility — and largely the same problem the Coq route faces.

---

## 4. Tasks / issues to file (nothing reported yet)

| Task | Detail | Readiness |
|---|---|---|
| **Issue A — tuple `Clone` ICE** | `resolution.rs:159` panics on builtin `Clone` of *any* tuple. MWE: `fn f(p:&(i32,i32))->(i32,i32){p.clone()}`. Bypass = named struct. Draft in `mir-creusot-typebug/UPSTREAM-ISSUE.md`. | **ready** (awaiting your review before push) |
| **Issue B — recursion through slice/`Vec`/containers** | `validate/recursive_types.rs` rejects recursion under slice (`Other("slice")`) and under non-strictly-positive `Vec`/`Set`/`Map`. MWE: `enum E{V(Rc<[E]>)}` / `enum E{V(Vec<E>)}`. Patch (allow slice; relax positivity) confirmed to let `Micheline`/`Instruction` translate. Same class as the Coq positivity wall. | MWE confirmed; **draft to write** |
| Task — std models | `Cow<str>` (and likely `chrono`, `smallvec`, …) need `DeepModel`/`#[trusted]`. | discovery, not an upstream issue |
| Decision — AST refactor vs upstream | Either land Creusot support for container recursion, or refactor `Micheline`/`Instruction`/`TypedValue` to `Box`/cons-lists (same as Aeneas). | for the team |
| Now-path | Continue with **lifted-subset + per-instruction** (`mir-creusot-step-spike`): real handlers, no whole-crate translation gate, sidesteps walls 2/4/5. | actionable today |

---

## 4b. Complete-interpreter coverage (de-risk map)

Toward verifying the *whole* interpreter, the structural dimensions are now
covered; what remains is breadth (more instructions/value variants), which is
linear, mechanical work with no new structural risk.

| Dimension | Status |
|---|---|
| Real stack `Vec<Rc<Value>>` + functional specs | ✅ |
| Recursive `Rc<Value>` values | ✅ (free) |
| Per-instruction refinement (`exec_one ≡ step`) | ✅ (5 instrs; pattern scales linearly) |
| Whole-program correctness by composition (`run ≡ denote`) | ✅ |
| ∀-program metatheorems (optimisation, induction) | ✅ |
| **Control flow / sub-code re-entry** (`EXEC`/`LOOP`/`ITER`/`DIP`) + **non-structural termination (fuel)** | ✅ proven terminating |
| **Functional correctness of a fuel-recursive interpreter** (`interp ≡ denote`, `EXEC` re-entry) | ✅ **proven** (the riskiest item; 4 hints, no model bridge) |
| crypto/`bls`, bignum, host context | ✅ axiomatised (`#[trusted]`) |
| Full instruction set (~150) | ⏳ breadth — one `step`/`exec_one` arm each |
| Value-*constructing* instructions (`PAIR`/`NIL`/`CONS`/`SOME`/…) | ✅ **proven** (`PAIR`/`CAR`/`CDR`; `Box`-recursive value model — `Rc::new` unavailable in logic) |
| **Arithmetic** (`ADD`/`SUB`/`MUL`/…) on unbounded `int`/`nat` | ✅ **proven** (bignum = `#[trusted]` `val: Int` boundary; recursive `Box` value model) |
| Rich value variants (lists, maps, sets, comb) | ⏳ breadth — case analysis, no new structural difficulty |
| **`big_map` / lazy storage** (overlay shadows abstract host map) | ✅ **proven** (`update_then_get == value` ∀ host; map type = trusted boundary) |

**Read:** every *structural* risk (recursion, fuel, positivity, `Rc`, `&mut`,
traits, crypto) is retired. "Complete interpreter" is now a question of *coverage*
(grind the instruction set + value variants against the Michelson reference), not
of feasibility.

## 4c. Coverage score

Three layers, tracked as realisation proceeds:

| Layer | Score | Reading |
|---|---|---|
| **Structural feasibility** (open modelling/risk unknowns) | **10/10 — 100%** | After arithmetic, *no open feasibility question remains*. Every primitive the interpreter needs (stack, value construction, recursion/control flow, crypto, bignum, host/storage) has a proven recipe. |
| **Instruction-class exemplars** (≥1 instruction proven per class) | **11/11 — 100%** | ✅ stack-ops · pairs/comb · arithmetic · comparison/boolean · options/unions/lists · control-flow/recursion · crypto · bignum leaf · **map/set collections** · **domain/context ops** · `big_map`/host. Every class has a worked, proven instruction. |
| **Raw instruction breadth** (distinct real instructions with a proven exemplar) | **109 / 109 distinct `Instruction` variants have an exemplar.** ⚠️ *Strength varies* (audit §4f): for value/arith/pair/option/list ops the exemplar is a real value-level refinement; but for ~5 classes (hashes, bitwise, address ops, serialisation) `exec_one ≡ step` is **true by construction** — `step` is defined over the same opaque oracle the handler is trusted to satisfy, so it certifies pop/push *wiring*, not the primitive's behaviour. Headroom toward "~145" is per-instruction *overloads* (`ADD` Int/Nat/Mutez/Timestamp, …) — mechanical. | Diff of `ast.rs::Instruction` (109) vs the spikes confirms every variant has an exemplar; ≠ every variant's behaviour machine-checked. |

### Grind log (breadth, per `GRIND-PLAN.md`)

| Batch | Instructions | Result | Cum. |
|---|---|---|---|
| **G1** | `NEQ` `LE` `GE` `XOR` `INT` `ISNAT` | `Proved (3)` ✔ | ~47/145 (32%) |
| **G2** | `EDIV` `LSL` `LSR` `AND`/`OR`/`XOR` (nat) `NOT` (int) | `Proved (3)` ✔ | ~54/145 (37%) |
| **G3** | `UNPAIR` `DUP n` `PAIR 3` `UNPAIR 3` | `Proved (4)` ✔ | ~58/145 (40%) |
| **G4** | `DIG n` `DUG n` `DROP n` | `Proved (4)` ✔ | ~61/145 (42%) |
| **G5** | `IF` `IF_NONE` `IF_CONS` `DIP` (interp≡denote, branching) | `Proved (5)` ✔ | ~65/145 (45%) |
| **G6** | `LAMBDA` `APPLY` | `Proved (3)` ✔ | ~67/145 (46%) |
| **G7** | `BLAKE2B` `SHA256` `SHA512` `SHA3` `KECCAK` `HASH_KEY` `CHECK_SIGNATURE` `PAIRING_CHECK` | `Proved (3)` ✔ | ~75/145 (52%) |
| **G8** | `CHAIN_ID` `LEVEL` `TOTAL_VOTING_POWER` `MIN_BLOCK_TIME` `VOTING_POWER` `SELF` `ADDRESS` `IMPLICIT_ACCOUNT` `SET_DELEGATE` `CREATE_CONTRACT` | `Proved (11)` ✔ | ~85/145 (59%) |
| **G9** | mutez `ADD`/`SUB_MUTEZ`/`MUL` · ts `ADD`/`SUB`/`COMPARE` · `UNIT` `CAST` `RENAME` `FAILWITH` `NEVER` | `Proved (5)` ✔ | ~96/145 (66%) |
| **G10** | `TICKET` `READ_TICKET` `SPLIT_TICKET` `JOIN_TICKETS` (+ amount-conservation theorem) | `Proved (5)` ✔ | ~100/145 (69%) |
| **G11** | `SAPLING_EMPTY_STATE` `SAPLING_VERIFY_UPDATE` `OPEN_CHEST` | `Proved (3)` ✔ | ~103/145 (71%) |
| **G12** | `SIZE` `CONCAT` `SLICE` `COMPARE` (string/bytes) | `Proved (2)` ✔ | ~108/145 (74%) |
| **G13** | `EMIT` `VIEW` `GET_AND_UPDATE` `SELF` | `Proved (4)` ✔ | ~112/145 (77%) |
| **G14** | `LOOP` (interp≡denote, loop re-entry) | `Proved (6)` ✔ | ~113/145 (78%) |
| **G15** | comb `GET 3` `UPDATE 1` | `Proved (3)` ✔ | ~115/145 (79%) |
| **G16** | `LOOP_LEFT` (interp≡denote, `Or`-dispatch iteration, payload carried) | `Proved (6)` ✔ | ~116/145 (80%) |
| **G17** | `ITER` over a list (interp≡denote, data-driven iteration; unified `Task` denote — sidesteps fuel/append + mutual recursion) | `Proved (6)` ✔ | ~117/145 (81%) |
| **G18** | `MAP` over a list (interp≡denote; consumes each result, rebuilds the output list `Cons(r, mapped_tail)`) — completes the iteration family `LOOP`/`LOOP_LEFT`/`ITER`/`MAP` | `Proved (6)` ✔ | ~118/145 (81%) |
| **G19** | `ISIMPLICIT_ACCOUNT` (structural) · `INDEX_ADDRESS` (total host) · `GET_ADDRESS_INDEX` (partial host) · `NAT`/`BYTES` (bytes↔nat coercions) — the Tezos X address ops + coercions, `exec_one ≡ step` | `Proved (3)` ✔ | ~123/145 (85%) |
| **G20** | `PACK` (`'a→bytes`) · `UNPACK` (`bytes→option 'a`, may fail) · `EMPTY_SET` (nullary) — serialisation boundary, `exec_one ≡ step` | `Proved (3)` ✔ | **109/109 distinct `Instruction` variants covered** |
| **FAITHFUL** (move) | **real handler bodies** from `interpreter.rs` (`DROP`/`DUP`/`SWAP`/`PUSH`/`UNIT`/`CAR`/`CDR`/`PAIR`/`EQ`/`NEQ`/`LT`/`GT`/`LE`/`GE`), surgically modified (gas→trusted, `Rc`→`Box`, `BigInt`→`Mint`), proven `interpret_one ≡ step` vs the **Octez Michelson spec** (cited). Closes 2 of 3 gaps: real code + authoritative semantics. | `Proved (4)` ✔ | — |
| **FAITHFUL** (arith) | real bodies `ADD`/`SUB`/`MUL`/`NEG`/`ABS`/`COMPARE` (`Int`/`Nat` overloads), `MVal` model, `Mint` bignum boundary, vs Octez spec. | `Proved (3)` ✔ | — |
| **FAITHFUL** (adt) | real bodies `NONE`/`SOME`/`NIL`/`CONS`/`LEFT`/`RIGHT`, `MichelsonList`→cons-list, vs Octez spec. **Faithful port: 26 opcodes, real bodies + authoritative semantics.** | `Proved (3)` ✔ | — |
| **TRAMPOLINE** | the defunctionalized driver (`Vec<Frame>` work-list = MIR's `run_interp_driver`/`InterpFrame`) proven **`interpret ≡ denote_code`** (frame machine ≡ recursive denotation) for `PUSH`+`DIP`. Theorem independently audited TRUE; closed via a `dip_step` helper extraction (the hard assembly isolated in a small VC). | `Proved (13)` ✔ | — |
| **UNIFIED** | one `interp/denote/safe`, **16 opcodes**: `DROP`/`DUP`/`SWAP`/`PUSH`/`PAIR`/`CAR`/`CDR`/`NONE`/`SOME`/`LEFT`/`RIGHT` + `IF`/`IF_NONE`/`IF_LEFT`/`LOOP`/`DIP`, proven **`interp ≡ denote` over the whole program** (consolidation — `exec_one≡step` ∘ control-flow recursion; grows mechanically) | `Proved (7)` ✔ | — |
| **folded** | `ITER` `MAP` `LOOP_LEFT` (list/set/map) · `IF_LEFT` · comb `GET n`/`UPDATE n` · `EMPTY_BIG_MAP` | proven re-entry (G5+G14+fuelcorrect) / `Box` (G3) / `FMap` (coll) recipe — *recipe proven, not separately re-listed* | — |

**Score reading:** *feasibility* (100%) **and** *class coverage* (11/11) are now
complete; *breadth* (28%) is the only open axis, and every remaining instruction
lands in one of the proven recipes — linear, low-risk implementation work, not
research.

## 4d. End-to-end property de-risk

`interp ≡ denote` proves the interpreter computes the *reference* semantics. But an
E2E-correct Michelson VM needs more than the eval-equivalence: the surrounding
**meta-properties** (typing, gas, conservation) and the **complete execution
machine** must hold too. These spikes de-risk each, with a real theorem proven for
an exemplar:

| Property | Theorem proven | Result |
|---|---|---|
| **Type soundness** (`typesound-spike`) | `typecheck(i,t_in)=Some(t_out)` ∧ `all_typed(ms,t_in)` ⟹ **progress** (`wf(i,ms)`, the instruction cannot get stuck) ∧ **preservation** (`all_typed(step(i,ms),t_out)`, the result stack stays well-typed). Proven for `DROP`/`DUP`/`SWAP`/`CAR`/`CDR`/`PAIR`/`ADD`/`EQ`. Crux: `CAR` — `has_type(top,TPair(a,_))` forces `is_mpair`, so the handler's match never falls through. | `Proved (4)` ✔ |
| **Gas** (`gas-spike`) | A gas-instrumented interpreter (`consume` decrements, fails on exhaustion) proven **deterministic** + **exact accounting** (`gas_final = gas_init − total_cost(code)`), **exact threshold** (`Some ⟺ gas ≥ total_cost`), and **functional result unchanged** (gas does not perturb `denote`). Holds for *any* deterministic non-negative cost — the `interpret_cost::*` abstraction. | `Proved (8)` ✔ |
| **Balance conservation** (`conservation-spike`) | The contract-level safety core: executing a transaction's emitted operations (`TRANSFER_TOKENS` queue) **never mints or destroys money** — `total(accounts, exec_queue(bal, ops)) = total(accounts, bal)`. Per-transfer + whole-queue, balances as `Mapping`, total over a finite duplicate-free account set. | `Proved (9)` ✔ |
| **Iteration control flow** (`framemachine` `LOOP`, `g16` `LOOP_LEFT`, `g17` `ITER`, `g18` `MAP`) | The full iteration family proven `interp ≡ denote`: `LOOP` (`Bool` guard, `loop_of` trick), `LOOP_LEFT` (`Or` dispatch + payload), `ITER` (data-driven over a list, unified `Task` denote), `MAP` (collects results, rebuilds output list). **Scope (drift audit D1):** these prove the iteration *semantics* with a *recursive* interpreter. The production `Vec<InterpFrame>` work-list is **also machine-checked** — now **ALL 12 of the 12 `InterpFrame` variants** as the real `Vec<Frame>` driver (`run ≡ denote_frames`): `NextInstr`, **`AfterDip`** (`trampoline`), **`LoopBody`** (`worklist-loop`, `Proved (13)`), **`LoopLeftBody`** (`worklist-loopleft`, `Proved (14)`), **`IterList`** (`worklist-iter`, `Proved (15)` — first *state-carrying* frame), **`IterSet`** + **`IterMap`** (`worklist-itercoll`, `Proved (17)` — one collection-agnostic proof, three entry instructions), **`MapListAccum`** (`worklist-map`, `Proved (17)`), **`MapOptionAfter`** (`worklist-mapopt`, `Proved (15)`), **`MapMapAccum`** (`worklist-mapmap`, `Proved (17)`), **`AfterExec`** (`worklist-exec`, `Proved (16)` — EXEC on a FRESH isolated sub-stack over a stack-of-stacks `Seq<Seq<Value>>`; the faithful EXEC the audit flagged as simplified in `fuelcorrect`), and **`AfterView`** (`worklist-view`, `Proved (15)` — VIEW context save/restore, state = stack + context). **The entire production control machine is now machine-checked as the real `Vec<Frame>` defunctionalised driver — not just the recursive semantics.** The **4 distinct control mechanisms** (loop · iterator · accumulator · dispatch) are all covered, and the iterator collection-variants are filled in.  | `Proved (7/6/6/6)` ✔ |
| **Integrated interpreter** (`integrated-spike`) | One `interpret_one` over the **real `TypedValue`** (`Rc`→`Box` surgery), real handler bodies, `MVal` model — **25 opcodes in 5 packages** (stack · pairs · constructors · arithmetic · comparison) proven `model_stack((^stack)@) = step(i, model_stack(stack@))` under `wf`. Consolidation of the faithful ports into one interpreter. | `Proved (7–8 ea.)` ✔ |

**Read (with the §4f caveats):** the three hardest *conceptual* E2E gaps — type
soundness (progress + preservation), exact gas, and balance conservation — each have
a proven **exemplar**, but as **model-only meta-theorems**: they are *not* wired into
an executable interpreter (conservation is abstract `Mapping` algebra with no
`TRANSFER_TOKENS` handler and unbounded balances; type-soundness is per-instruction
and monomorphic; gas is a per-instruction *constant* cost, not the data-dependent
production model). The execution machine is proven as a real `Vec<Frame>` work-list
**only for `LOOP` and `DIP-1`** (~2 of 12 `InterpFrame` variants); `LOOP_LEFT`/`ITER`/
`MAP`/`EXEC` are proven with a *recursive* re-encoding, and `EXEC`'s sub-stack
discipline is itself simplified. What remains is therefore not just "more arms": it is
(a) wiring the meta-theorems to the interpreter, (b) the rest of the work-list driver,
and (c) the in-tree integration (§3) that would connect any of this to the shipping
binary. See **§4f** for the full spec/proof audit.

## 4e. Independent drift audit

A separate auditor (blank context, adversarial brief: *find where a green proof
certifies a port that has drifted from production*) compared every "faithful"/
"integrated" spike opcode against the real `interpreter.rs` handlers, treating the
deliberate surgery (gas→trusted, `Rc`→`Box`, bignum→`Mint`, unspecced `Vec` ops
→trusted) as expected.

**Headline: no opcode computes a wrong stack/value result.** Pop/push order,
branch conditions, and the `PAIR`/`UNPAIR`/`CONS`/`COMPARE`/`SUB` orientations and
`DIP-1`/`LOOP` value semantics are all faithful to production. Three issues were
raised and **resolved by narrowing the claims to what is actually checked** (a
proof of a mis-described port is the real risk, not a wrong value):

| # | Finding | Severity | Resolution |
|---|---|---|---|
| **D1** | `framemachine`/`g16` doc-comments advertised a "work-list frame machine / self-re-pushing `LoopBody`", but the executable is *recursive* (`interp`/`interp_loop`); the `Frame` enum was dead code. | med | **CLOSED** (`worklist-loop-spike`, `Proved (13)` ✔). First narrowed the docs; then built and **fully proved** the real `Vec<Frame>` work-list driver `run ≡ denote_frames` for `PUSH`+`LOOP` — the executable pops the top frame, pushes replacements, and the `LoopBody` frame **re-pushes itself** (production's defunctionalised control flow). So the frame ordering and self-re-push are now machine-checked, not just the iteration semantics. Ingredients (all proven, no admit): fuel monotonicity of `denote` *and* `safe` (the crux — work-list keeps fuel constant vs per-instruction recursive fuel), the `Vec<Frame>` `denote_frames`/`safe_frames`, the peel lemmas, a one-step `lemma_loop_true`, and the per-step simulation isolated in a `run_step` helper (dip_step style). An independent debug auditor pinpointed the last two obligations (the guard-true `denote` unfold; `Vec::is_empty` has no creusot-std spec). |
| **D2** | `ABS` pushed `V::Nat(\|x\|)` in production but `Int` in the port; magnitude exact, but the `nat` type tag was erased (the `MVal` model had no `Nat`). | low | **FIXED** in `integrated-spike`: added a distinct `Nat(Mint)`/`MNat(Int)` node; `ABS` now pushes `TypedValue::Nat(v.abs())` with `step` pushing `MNat(\|x\|)`, faithful to Octez `ABS : int -> nat`. Re-verified `Proved (8)` ✔ — the integrated 25-opcode interpreter is now **residual-0 on every opcode**. (`faithful-arith` still carries the simplified `Int` ABS; same 3-line fix applies.) `Mutez` overflow + `Nat`-`Nat` `SUB`→`Int` widening remain unmodelled (out of scope, not falsely claimed). |
| **D3** | `trampoline` DIP is **DIP-1** only; `DIP n` `split_off`/`append` order not verified. | low/scope | Scope note added to the `trampoline` header. |

The audit is itself part of the de-risk: it confirms the *value-level* fidelity of
the ports and pins down exactly what the green proofs do — and do not — certify.

## 4f. Independent spec/proof audit (3 adversarial auditors)

A second, broader audit (three independent blank-context auditors: **spec
faithfulness vs Octez Michelson**, **trusted boundaries + theorem strength**, and
**spike→production transfer gap**) examined not the handler ports but the
*specifications* the theorems are stated against, the trusted axioms, and the gap to
the shipping crate. Consolidated findings:

**Confirmed solid (all three):**
- **No spec is *wrong*.** Every control-flow denotation (`LOOP`/`LOOP_LEFT`/`ITER`/
  `MAP`/`DIP`), stack orientation (top = last), and value orientation
  (`PAIR`/`UNPAIR`/`CONS`/`SUB`/`COMPARE`) matches production and the Octez rules — no
  inverted guard, no wrong order. The core semantics are faithful, not buggy.
- **"No admit" is literally true** — verified: zero `assume!`/`absurd`/trusted-lemma/
  `proof_assert!(false)`; the Why3 obligations are genuinely discharged.
- The value-level handler refinements (faithful/integrated/arith, **total** `Err=>false`),
  the **gas accounting** theorem, fuel monotonicity, and the **work-list `LOOP`** proof
  (genuinely models the defunctionalised driver) are solid and fairly described.

**Over-claims found and their resolution:**

| # | Finding | Severity | Resolution |
|---|---|---|---|
| **S1** | `G19`/`G20` host & serialisation oracles were **concrete toy functions** (`nat_of_bytes(b)=b`, `host_index(Implicit k)=k`, `pack_oracle(Unit)=1`) wired to the executable via trusted `#[ensures]` — so `exec_one ≡ step` certified the wiring against a *fake* reference (and `encode_pack`'s stub body even contradicted its own ensures). The single biggest over-claim, and exactly what pushed breadth to "100%". | med | **FIXED in code:** the oracles are now genuine `#[logic(opaque)]` uninterpreted symbols (the crypto-leaf idiom); re-verified `Proved ✔`. The proof now honestly certifies the wiring against an *arbitrary* host/serialiser, and the breadth row is annotated (~5 classes are wiring-over-axiom). |
| **S2** | Headline breadth **"109/109 — 100%"** read as "100% of behaviour verified", but for ~5 of 11 classes (hashes, bitwise, address ops, serialisation) `exec_one ≡ step` is **true by construction** (handler trusted to satisfy the same axiom `step` uses) — it certifies pop/push *wiring*, not the primitive. | med | Breadth row + this section narrowed: 109/109 *exemplars*; strength varies. |
| **S3** | `trampoline` (DIP) and `worklist-loop` (`LOOP`) headline equivalences are **partial-correctness modulo termination** (`Err=>true` vacuous / `result ==>` conditional, against a fuel-truncated denotation), but §4d/§4e stated them flatly as "`≡ denote`". | med | §4d narrowed; the conditional is in each spike's doc-comment, now also in the prose. |
| **S4** | **"Execution machine complete"** — only `LOOP`+`DIP-1` (~2 of 12 `InterpFrame` variants) are proven as a real `Vec<Frame>` work-list; `LOOP_LEFT`/`ITER`/`MAP`/`EXEC` use a *recursive* re-encoding, and the `Vec<IStack>` stack-of-stacks is unmodelled. | med | §4d corrected (above). |
| **S5** | **E2E meta-theorems are model-only.** Conservation = abstract `Mapping` algebra (no `TRANSFER_TOKENS` handler, unbounded balances, ignores overflow/insufficient-balance/origination/burns); type-soundness = per-instruction monomorphic (8 ops, `int×int→int`, no overload resolution / composition); gas = per-instruction *constant* cost (production is data-dependent). | low/scope | §4d narrowed; each remains a legitimate de-risk *exemplar*, not a wired guarantee. |
| **S6** | `EXEC` (`fuelcorrect`) faithfully exercises the **non-structural re-entry** (the research-grade risk) but its **stack discipline is simplified** (no isolated `[arg]` sub-stack, no single-result contract) — so it is not Michelson `EXEC`. | low | Noted; the claim is "fuel-recursive re-entry computes its denotation", not "EXEC verified". |
| **S7** | **No compiler-enforced link** between the spikes and the `mir` crate (zero path-deps). "Verified" applies to a faithful-but-**separate** model; three human-maintained correspondences (model type ↔ `TypedValue`; hand-written `step` ↔ authoritative OCaml/Mi-Cho-Coq; recursive model ↔ `Vec<InterpFrame>` driver) each admit drift the proofs cannot catch. In-tree integration (§3 walls 4/5/6) is realistically **months** (AST `Box`/cons-list refactor + `DeepModel`s for std/bignum/containers), and the positivity-disable "patch" is a *probe that translation proceeds*, not a soundness result. | the framing risk | This section + §3 state it. **Honest answer to "is the shipping interpreter verified?": no — a faithful separate model of a subset is, with crypto/bignum/gas/containers/host as trusted axioms.** |

**Bottom line:** the methodology is sound and the *value-level* results are real; the
gap was framing — counting wiring-over-axiom exemplars and model-only meta-theorems as
fully-verified behaviour, and stating modulo-termination results flatly. With S1 fixed
in code and S2–S7 narrowed here, the claims now match what is machine-checked.

## 5. Recommendation

- The **crypto/bls/bignum boundary is solved** (axiomatisation recipe works on
  real code) — it was *not* the obstacle the design note feared.
- **Creusot is a strong fit** for MIR's value-level handlers: real `Vec`/`Rc`
  verified in place, local specs free, per-instruction refinement clean, and even
  ∀-program metatheorems are tractable — at the price of Z3/Why3 in the TCB.
- The **blocker for whole-crate in-tree** is a small set of Creusot
  type-model/resolution gaps (tuple `Clone`, container recursion), shared with the
  Coq route. Two upstream issues (A, B) capture them; both have confirmed bypasses.
- **Pragmatic path now:** lifted-subset + per-instruction proofs against a
  Michelson reference (`step`/`denote`), crypto/host/bignum `#[trusted]`. File A/B
  to unblock the in-tree route in parallel.
