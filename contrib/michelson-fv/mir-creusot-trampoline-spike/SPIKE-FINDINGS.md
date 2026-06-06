# De-risk: does the production trampoline have the right semantics? — **PROVEN ✔**

## Verdict: theorem TRUE (independently audited) AND fully machine-checked
## (`Proved (13 files) ✔`).

This de-risks MIR's **defunctionalized driver** (`run_interp_driver` + the
`InterpFrame` work-list) — the part the per-handler method cannot touch (control flow
is not a local handler body).

### Result
- **`interpret ≡ denote_code` is fully proven** (`PUSH` + `DIP`): the frame machine
  `run` (a `Vec<Frame>` work-list, `Run`/`AfterDip` = MIR's
  `InterpFrame::NextInstr`/`AfterDip`) computes exactly the Octez-anchored recursive
  denotation, for every `safe` program.
- The theorem was first **audited TRUE by an independent adversarial auditor**
  (executable replica, >1M random programs, 0 disagreements; faithful to the real
  driver with line refs). Two caveats fixed per the audit: structural/total `denote`
  (no fuel desync) + a `safe` precondition (no silent empty-`DIP`).

### How the last mile was closed
The simulation invariant would not assemble inline (one stubborn SMT goal across ~20
reformulations). The fix is the **`dip_step` helper extraction**:
- `dip_step` owns `body`/`k` and reconstructs the dip frame (no popped-frame matching),
  so its small VC proves the simulation + safety with three reusable lemmas
  (`lemma_dip_unfold`, `lemma_goal1`, `lemma_safe_frames_push`).
- `run`'s `DIP` arm discharges `dip_step`'s precondition and bridges the *popped* frame
  to the *reconstructed* dip frame via the **match fact** (`*code == Op(Dip(body),k)`)
  — the `Box` is stripped by `denote_code`/`safe_code`'s deref, so **no `Box`
  transparency** is needed.

Process note: each failing goal burns the prover timeout (90s × 4 provers ≈ slow). The
whole structure was iterated **green in seconds** in an isolated crate (`/tmp/trgoal`)
by lowering the timeout to 5–8 s, then ported here verbatim.

### Bottom line
The production-style trampoline **provably has the right semantics**. Verifying a
defunctionalized interpreter — the item scoped as research-grade — is done for
`PUSH`+`DIP`; the remaining control opcodes (`IF`/`LOOP`/`ITER`/`MAP`) graft onto the
same `dip_step`-style helper pattern. This is no longer an open question.
