# Creusot spike — Path C: `serve ≡ denote` (value fragment, incl. journaled crossings)

**Date:** 2026-06-15
**Verdict:** `Proved (5 files) ✔` — no `#[trusted]`, no `admit`/`assume`.

## What is proved — the deep end

A closed-form **value denotation**
`denote(ledger, burned, prog, fuel) -> (ledger', burned', applied?)` is proved
**equivalent** to a `serve` replica that runs the *real journaling*
(`checkpoint`/`commit`/`revert`), for any program over the value fragment
`{Done, Fail, Transfer, Crossing}` with **shared accounts**:

```
serve(w, p, fuel):  let d = denote(int_view(pre.ledger), pre.burned, p, fuel);
  int_view((^w).ledger) == d.0  ∧  (^w).burned == d.1  ∧  (result == Applied) == d.2
```

So `serve`'s value behaviour — **functional effect *and* atomicity, together** — is
pinned to a single closed-form denotation. The `Crossing` (= `CracValToMich`) case
is the substance: `denote` mirrors the journaled crossing's conditional
**commit** (body `Applied` + burned-headroom ⟹ keep the post-body state, realize
`dust`) vs **revert** (else ⟹ restore the pre-crossing ledger + `burned`, `catch`
decides continuation), and the `serve` replica's `checkpoint`/`transfer`+`burn`
legs/`commit`/`revert` is proved to match it exactly.

## How (proof structure)

- **`Seq<Int>` ghost model** for the computed ledger values (`int_view` +
  `int_view_set` bridge); `denote`/`step`/`legs`/`step_ok`/`xvalid`/`xfunded` are
  `#[logic(open)]` over `Seq<Int>`.
- The crossing's two failure modes are split to match `serve`: **invalid**
  (`!xvalid`: bounds/`from≠to`/`dust≤amt`) ⟹ `Reverted` directly; **underfunded**
  (`!xfunded`) ⟹ revert + `catch`.
- Key guiding asserts in the `serve` replica's crossing arm: the value legs
  (`transfer` then `burn`) collapse to `legs(pre)` (`ext_eq`, double-`set` on `to`);
  each revert restores `int_view(ledger) == pre` (the denotation's `s`).
- Structural recursion over `Prog` (`#[variant(fuel@)]` on the executable `serve`).

## Verify

```
cd contrib/nac-fv/nac-creusot-denote-spike
eval $(opam env --switch=/home/saroupille/.local/share/creusot --set-switch)
export PATH=$PATH:$HOME/.cargo/bin:$HOME/.local/share/creusot/bin
timeout 1800 cargo creusot 2>&1 | tail -4
# → Proved (5 files) ✔
```

## Scope — now TOTAL over the full `Prog`

`serve ≡ denote` covers **every** `serve` constructor (updated 2026-06-15):
`Done`, `Fail`, `Transfer`, `Crossing` (`CracValToMich`), and the previously-omitted
`WriteEvm` / `WriteMich` / `EmitMich` / `FailMich` (ledger-identity arms — they
write evm/mich/receipt state, projected out of `(ledger, burned)`) and
`CracToMich` (a journaled **body-frame** with no value legs: commit keeps the
body's ledger effect, revert restores). So this is the complete `(ledger, burned)`
value denotation of `serve`.

Tier B: `Vec<u64>` ledger + `u64 burned` (`atom-spike`'s shape). A `serve ≡ denote`
that *also* tracks the projected-out evm/mich/receipt state would extend the
denotation tuple with those components — mechanical, and orthogonal to the value
semantics proved here. The denotation is on a `serve` replica faithful to
`atom-spike`'s journaled `serve`; restating it as an ensures on the literal
`atom-spike` `serve` is the Path A relationship (done there for a single crossing).
