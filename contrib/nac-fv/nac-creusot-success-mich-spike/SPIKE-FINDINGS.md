# Creusot spike — success-path (Michelson side): the value crossing credits the destination

**Date:** 2026-06-14
**Gap:** the atom-spike's `CracValToMich(from, to, amt, dust, …)` (EVM→Michelson
value crossing) proves conservation (`Σ`) + safety (revert restores) but never the
**positive** effect — that on `Applied` the Michelson destination actually
received the value. So `Applied` was vacuous on the Michelson side too.

**Verdict:** `Proved (4 files) ✔` — no `#[trusted]`. (Extended 2026-06-14 with the
reverse crossing `crac_to_evm` and a `round_trip` chain-abstraction theorem.)

## What is proved

A two-runtime world `World { evm: Vec<u64>, mich: Vec<u64>, burned: u64 }` and a
`crac_to_mich` crossing (debit EVM source by `amt`, credit Michelson destination
by `amt − dust`, burn `dust`; guarded: funded, no overflow, `dust ≤ amt`):

- **`Applied` carries the exact cross-runtime transfer**: EVM source `−amt`,
  Michelson dest `+(amt − dust)`, `burned += dust`, **every other cell of both
  ledgers unchanged**.
- **`Reverted` is atomic**: both ledgers and `burned` unchanged.
- **`crac_to_mich_conserves`** — corollary: on `Applied`, the touched EVM cell +
  touched Michelson cell + `burned` is invariant (value leaving EVM = received by
  Michelson + burned). The local, machinery-free route to ATOM-3's global
  `Σ + burned` conservation.
- **`crac_to_evm`** — the reverse crossing (Michelson → EVM), mirror of the
  above: `Applied` carries the exact transfer, `Reverted` atomic. Both crossings
  carry a **result-iff-guard** ensures (`Applied ⟺ funded ∧ no-overflow`).
- **`round_trip`** — **chain abstraction**: EVM `acc` → Michelson `m` → EVM `acc`.
  Under funding preconditions, both legs commit and the EVM account nets to
  `initial − 2·dust` (two crossing costs), the Michelson account is restored, and
  `2·dust` is conserved into `burned`. So the realistic round-trip cost is proved
  to be exactly the two crossings' realized dust — value is not lost.

## Verify

```
cd contrib/nac-fv/nac-creusot-success-mich-spike
eval $(opam env --switch=/home/saroupille/.local/share/creusot --set-switch)
export PATH=$PATH:$HOME/.cargo/bin:$HOME/.local/share/creusot/bin
timeout 1200 cargo creusot 2>&1 | tail -6
# → Proved (2 files) ✔
```

## Scope

Tier B: each ledger a `Vec<u64>`; `dust` the realized cross-runtime loss tracked
in `burned` (cf. ATOM-3). Together with the EVM-side `nac-creusot-success-path-spike`
(single / fee / two-step transfers), the success path now carries the exact
intended effect on **both** runtimes. Remaining: the general N-step program fold
(blocked on the `Seq<u64>` computed-value friction — under separate investigation).
