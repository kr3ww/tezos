# Spike: Step C.3 — the wiring, an executable work-list decoder

**Result (part 1):** `Proved (decode_wl.coma) ✔` — the IMPERATIVE work-list
decoder is **total** (terminates + panic-free) on any input.

## What this is

The executable shape of `decode_micheline`, minus arena/lifetimes/SmallVec (the
patch-set types: `Box`, `Vec`). `decode_wl(b: &[u8]) -> Option<(Mich, usize)>`
runs a `Vec<Frame>` work-list with a **two-mode loop** (`delivering == None` ⇒
parse a value; `Some(v)` ⇒ deliver `v` to the stack), building the binary tree.
`Mich` carries a real `u64` leaf so the decoder can construct values (the C.2
`Mich` used the logic `Int`, which is not exec-constructible — a real exec/logic
bridge point).

## Part 1 — totality (done)

Proven: `decode_wl` never panics and always terminates. The interesting part is
the **variant** of a work-list that *pushes* frames: remaining bytes alone do not
decrease on a deliver/finalize step. The measure that works is lexicographic-ish:
```
2*(b.len() - pos) + stack.len() + (if delivering == None { 0 } else { 1 })
```
Every iteration strictly decreases it: a Parse-leaf consumes 2 bytes (−4) and
sets delivering (+1); a Parse-pair consumes 1 byte (−2) and pushes a frame (+1);
a deliver-to-PW0 pushes PW1 but clears delivering (net −1 via the mode bit + the
re-push is offset by the byte budget…); a deliver-to-PW1 pops a frame (−1).
First-try green — the two-mode loop, `Vec<Frame>` push/pop, and `Box` tree
construction all translate cleanly (consistent with Steps B/C: imperative
plumbing is digested; the walls were byte *patterns*, not loops).

## Part 2 — correctness refinement (done)

**Result (part 2):** `Proved (25 files) ✔` — `decode_wl` **refines the recursive
`dec`**:
```
decode_wl(b) = Some((m, k))  ⟹
    run(rf(b.len()+1), Parse, [], b.deep_model()) = Some((view(m), b.deep_model()[k..]))
```
and `run ≡ dec` (the C.2 `theorem_equiv`, copied in and re-proven here), so the
imperative decoder yields exactly the recursively-specified value. Nothing
`#[trusted]`/`admit`/`opaque`; `decode_wl`'s body and totality `#[variant]` intact.

How it closed (the loop invariant):
* The whole C.2 logic stack was brought in (`LMich`, `dec`, `run`, the mono
  lemmas, `cost`, `rf`, `lemma_sim`, `theorem_equiv`) plus an exec↔logic bridge
  `view` / `view_stack` / `view_mode`.
* The invariant carries `run(*g, view_mode(delivering), view_stack(stack@),
  b[pos..]) == run(2n+1, Parse, [], b)` with a **ghost fuel `*g` that decrements
  by exactly 1 per iteration** (one `run` step per loop iteration). The fixed
  decrement telescopes the invariant across iterations with **no monotonicity
  bridging mid-loop** — the key idea. A linear `g0 = 2n+1` suffices for the loop
  (iterations bounded by the totality variant `2n`); the ensures is stated at the
  capstone's `rf` budget, bridged once at the return via `lemma_mono_run`.
* Each loop branch is matched to a `run` step by a `#[logic(open)]` bool step
  lemma (`step_parse_*`, `step_deliver_*`); `view_stack` is defined back-recursive
  so exec `push`/`pop` align with the definitional unfolds.

## Significance

The full decode-side chain is now proven **on the executable form**: an imperative
`Vec<Frame>` work-list decoder (the architecture of the real `decode_micheline`,
on patch-set types `Box`/`Vec` instead of arena/`SmallVec`) that **terminates,
never panics, and computes exactly the recursive-descent specification**. What
remains for the literal shipping function is only swapping the patched types for
the real ones (`Arena`/lifetimes/`SmallVec`) — Creusot plumbing friction, no new
mathematical content.

## How to verify

```sh
cd mir-creusot-decode-wl-exec-spike && cargo creusot   # -> Proved (decode_wl.coma) ✔
```
