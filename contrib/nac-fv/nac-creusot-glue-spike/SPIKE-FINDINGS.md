# nac-creusot-glue-spike — findings

**Status: Proved (11 files) ✔ — no admits, no `#[trusted]`. The
three-half frame composition of prod's glue
(`revm-etherlink/src/journal.rs:319-349`), in prod's EXACT asymmetric
order — michelson opens FIRST (`:320-324`) and closes LAST
(`:327-333`/`:336-349`) — restores all three state spaces jointly on a
caught failure: `theorem_a8_glue_joint_restore`, for any body program,
any state, any fuel.**

Each half is abstracted to its PROVEN CONTRACT SHAPE (capture/restore/
discard over a private state space): the michelson journal satisfies it
(atom-spike twin), the layered state does (withdrawal spike), the inner
EVM journal does (evmj spike — there the shape is implemented by replay,
not snapshots, but the CONTRACT is the same; that contract equivalence
is exactly what the evmj spike proved). The glue spike machine-checks
that composing three such disciplines in prod's order yields joint
restoration.

## PG — fidelity ledger

1. **Disjointness is syntactic in the model** (`WriteM`/`WriteL`/
   `WriteE` target one half each); in prod it is a review fact: the
   michelson durable subtree (`/tez/...`), revm's `EvmState`, and the
   layered side queues do not alias. This is THE remaining content of
   the glue residue.
2. **The michelson error path is out of scope** — its deferred-error
   discipline is A15 (characterized by code-read, sound by
   classification).
3. **The halves are snapshot-shaped here**; the evmj spike justifies
   abstracting the replay implementation to this contract.
4. Stack alignment (`aligned`) mirrors prod's invariant that the three
   stacks move together — enforced by construction in prod (single call
   site per op).

## Notes

- First-shot green (11 ✔) — the joint capital needed only one hop per
  frame arm (the captured-content triple at the watermark).
