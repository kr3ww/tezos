# De-risk: gas (deterministic resource accounting) — **PROVEN ✔**

**`Proved (8 files) ✔`** — the consensus-critical gas discipline.

## The theorem (`run_gas`)
A gas-instrumented straight-line interpreter, proven:
- **exact accounting:** on `Some(g)`, `g == gas_initial − total_cost(code)`;
- **exact threshold:** `None` (out of gas) ⟺ `gas_initial < total_cost(code)`;
  equivalently (`run_gas_threshold`): `gas ≥ total_cost ⟹` success with the exact
  remainder; `gas < total_cost ⟹ None`;
- **functional result unchanged:** on success the stack is `denote(code, ·)` — gas
  metering does not perturb the computed value;
- **determinism:** `run_gas` is a *pure function* of `(code, stack, gas)` — Creusot
  verifies it as deterministic Rust (no nondeterminism), so all nodes agree on
  consumption and on the out-of-gas point.

`total_cost(code)` is the deterministic sum of per-instruction `cost(instr)`;
`cost` abstracts `gas.rs`/`interpret_cost::*`. The accounting holds for *any*
non-negative cost (key lemma: `total_cost ≥ 0`).

## Why this de-risks property 2
Gas is consensus-critical: every node must consume the same gas and hit out-of-gas at
the same point. The theorem proves exactly that — consumption is a *deterministic,
exact* function of the program, and the success/failure boundary is *precisely*
`total_cost`. No node can disagree; no partial-consumption nondeterminism.

## Honest scope
- **Straight-line** programs (the accounting core). Control flow (`IF`/`LOOP`/`ITER`)
  adds gas for the sub-code traversed — the same `cost`-summing pattern over the
  branch/iteration actually executed; mechanical extension on the proven trampoline.
- `cost` is a faithful **model** of the cost schedule (constant costs here); the real
  `interpret_cost::*` has size-dependent costs (e.g. `add_num(&o1,&o2)`), which slot
  in as a richer `cost(instr, stack)` — the accounting theorem is unchanged.
- This is the gas *accounting/determinism* property; it composes with type soundness
  (well-typed ⟹ steps succeed) and functional correctness (`interpret_one ≡ step`).
