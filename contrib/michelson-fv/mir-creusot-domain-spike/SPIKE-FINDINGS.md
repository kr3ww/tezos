# Spike findings — domain / blockchain (context) instructions

**Result:** `Proved (10 files) ✔` — `AMOUNT`, `BALANCE`, `NOW`, `SENDER`,
`SOURCE`, `SELF_ADDRESS`, `CONTRACT`, `TRANSFER_TOKENS`. The **last instruction
class** — now 11/11 classes have a proven exemplar.

## Structure

These are exactly the **"context" Mi-Cho-Coq omits**. Model the execution context
as an **abstract host** (`trait Context` with logic views `amount`/`balance`/`now`/
`sender`/…), thread it explicitly, and give each reader a contract
`result == ctx.<field>()`. No `#[trusted]` on the instructions themselves — the
host trait is the (single, declarative) boundary.

- `CONTRACT` is a **partial host lookup** (`address → Option<handle>`), proven to
  return `Some` iff the host recognises the address.
- `TRANSFER_TOKENS` **emits an internal operation**, proven to append exactly the
  requested `(dest, amount)` to the output operation list and grow only the tail.
- A small composite law (`AMOUNT` then `BALANCE`; `TRANSFER` records its effect)
  confirms context reads/effects compose.

## Coverage delta — milestone

- Instruction-class exemplars: **11/11** — every class now has a worked, proven
  instruction.
- Raw breadth: ~33 → **~41 / ~145 ≈ 28%**.
- Structural feasibility: **100%**.

**Reading:** both *feasibility* (100%) and *class coverage* (11/11) are now
complete. What remains is purely **raw breadth** — the ~104 other instructions,
each a known-recipe arm with no open question. This is implementation grind, best
tracked as a normal engineering task, not a de-risking spike.
