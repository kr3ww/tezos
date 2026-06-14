# Creusot spike — journaled crossing: commit-functional / revert-atomic dichotomy

**Date:** 2026-06-15 (deep-end, Path B)
**Verdict:** `Proved (3 files) ✔` — no `#[trusted]`.

## What this is

The crossing-level analog of the primitive unification, on the **real
`CracValToMich` journaling shape** (`nac-creusot-atom-spike`'s `serve`:
`checkpoint` → value legs → body outcome → `commit` *or* `revert`). It proves the
dichotomy that combines **functional-success with atomicity** in one statement:

- **commit** (body `Applied` + burned-headroom): the value crossing is realized
  *exactly* — `from −amt`, `to +(amt−dust)`, every other cell unchanged, and
  `burned += dust`;
- **revert** (body failed, or no headroom): the **whole frame** is undone — the
  ledger is restored byte-for-byte and `burned` is unchanged (atomic).

The value legs use the now-functional `ledger_transfer`/`ledger_burn` shape
(debit `amt`, credit `amt`, burn `dust` from the destination = net `+(amt−dust)`).
`checkpoint`/`revert` are modelled by an element-wise `copy` (no `clone` axiom).

## Faithfulness + scope

The body is modelled **ledger-neutral** (a callee moving no value of its own) for
the *commit* functional statement; the *revert* (atomic) statement holds for
**any** body outcome, since revert restores the snapshot taken before the legs.
This matches `atom-spike`'s `serve` `CracValToMich` arm: on `Applied` it commits
(keeps the post-legs state), else it reverts wholesale (restoring the ledger and
`b0` for `burned`). `Vec<u64>` ledger = `atom-spike`'s `ledger.state` shape;
`burned` = the realized-dust counter (cf. ATOM-3).

## Verify

```
cd contrib/nac-fv/nac-creusot-crossing-fold-spike
eval $(opam env --switch=/home/saroupille/.local/share/creusot --set-switch)
export PATH=$PATH:$HOME/.cargo/bin:$HOME/.local/share/creusot/bin
timeout 1200 cargo creusot 2>&1 | tail -4
# → Proved (3 files) ✔
```

## Where this lands the deep-end

The journaled crossing's **functional + atomicity dichotomy** is now proved on the
real journaling mechanism (the safety/Σ half was already in `atom-spike`; this
adds the **positive commit-path functional effect** + the explicit revert-atomic
statement, threading `burned`). Combined with the primitive unification
(`ledger_transfer`/`_with_fee`/`ledger_burn` functional, 2026-06-15) and the
serve-recursion fold (`nac-creusot-serve-fold-spike`), the functional-success
content now spans primitives → serve recursion → journaled crossings. **Remaining
(Path A):** compose this dichotomy into the full `atom-spike` `serve` ensures for a
restricted crossing class (the genuine on-`serve` statement) — medium risk to the
57-file core, the deliberate next step.
