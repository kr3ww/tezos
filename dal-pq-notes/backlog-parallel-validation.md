# ZODA PoC — backlog: parallel (batched) gossip validation

*(2026-08-06. Companion to [backlog.md](backlog.md); scoped to the batched /
multi-domain message-validation path introduced in `Message_validation.validate_batch`.)*

Same contract as [backlog.md](backlog.md): each entry names what motivated it and
the current (deliberately simpler) state in the code, so a green test suite is not
mistaken for coverage. Removing an item means implementing it or explicitly
deciding against it.

## Context

The ZODA node validates received gossip messages **in batches**, dispatching the
per-line Merkle checks to the shared `Tezos_bees.Task_worker` domain pool:

- `src/lib_zodal_node/daemon.ml:1112` passes `~batching_interval` to
  `Gossipsub.Worker.make` **unconditionally**, so `message_handling = In_batches`
  (`src/lib_gossipsub/gossipsub_worker.ml:1125`) and the batch hook set at
  `daemon.ml:1132` is the one that validates every line received over gossip.
- `src/lib_zodal_node/message_validation.ml:140` (`validate_batch`) resolves the
  publication bundle per message, then fans the line checks out over at most
  `max_parallel_line_validation_tasks` domains, round-robin.

Consequence for coverage: the whole `zodal.ml` suite — including Seam 1
(`test_monitor_attestable_slots`, `tezt/tests/zodal.ml:628`) and the attest
end-to-ends (`:728`, `:1649`, `:1759`) — **does** run through `validate_batch`,
and passes (full suite green on 2026-08-06). So the happy path is covered. What
follows are the paths the happy path cannot reach.

Observed motivation: the pqpark sweeps run against the
`zodal-20260805-parallel` image
(`hw-sweep-slot-producers-20260805-152804` and `-154842`) report
`attestationRate: 0` with `publicationBySlot` at 30/30 — publications land, no
slot is ever attested — while the tezt suite is green on the same code.

---

## 1. Exceptions escape `validate_batch` and take the whole batch down

- **Motivated by:** [zoda-agents.md](zoda-agents.md) §1 (faithful-sibling
  discipline): the KZG sibling guards this and the ZODA port does not.
- **Current state:**
  - `validate_lines` calls `Cryptobox.verify_line` with **no exception guard**
    (`message_validation.ml`, `validate_line` / `validate_lines`).
  - `message_validation.ml:210` finishes with
    `Tezos_bees.Task_worker.bind_and_raise_all`, which **raises** if any task
    returned `Closed | Request_error | Any exn`.
  - Both raises propagate out of the `Validate_message_hook` batch callback,
    i.e. out of `GS.apply_batch` inside the gossipsub worker's event loop.
  - The KZG sibling deliberately avoids this: `src/lib_dal_node/message_validation.ml:503`
    catches `| exception exn ->` inside the task, marks the offending sub-batch
    `Invalid` (halving recursion so honest shards mixed in are not invalidated)
    and emits `emit_batch_validation_error`. Its own `bind_and_raise_all`
    (`:539`) therefore never fires in practice.
- **Failure mode:** one malformed line from one peer — or a dead Task_worker
  switch (`src/lib_bees/task_worker.mli`: the worker "inherits the main event
  loop switch … if this switch is terminated, it will result in an inoperative
  task worker") — takes out the **entire batch**: no line in it is validated,
  none is stored, the attestable verdict stays negative, the DAL bitset stays
  empty. That is exactly the sweep symptom, and it is invisible in tezt because
  every peer there is honest and the crypto never raises.
- **Fix:** guard `validate_line` per line (verdict `Invalid` on exception, à la
  KZG) **and** consume the `Task_worker` result list positionally instead of
  `bind_and_raise_all`, so a failed task degrades its own lines rather than the
  batch. Log the exception at **Warning** with `(level, slot_index)`
  ([zoda-agents.md](zoda-agents.md) §4 — a dropped batch must be diagnosable
  from the node log, not from a bisect).

---

## 2. `validate_batch` has no unit test

- **Motivated by:** [zoda-agents.md](zoda-agents.md) §3 (make the mechanism
  observable in tests) and §2 (a permissive default is a stub — here the
  permissive input is "all peers honest").
- **Current state:** `src/lib_zodal_node/test/test_message_validation.ml` has 15
  cases, **all** against the single-message `validate` (honest line, tampered
  cell, forged path, wrong coordinates, cross-slot bundle, kind/content
  mismatch, aged-out `Outdated`, retention bounds, …). There is **not one case**
  for `validate_batch`. Nothing pins that the batched verdicts agree with the
  single-message ones, nor that the round-robin split preserves the
  message↔verdict position mapping (`split_round_robin` reverses within buckets;
  correctness rests entirely on the `position` field).
- **Improvement:** the cheap, deterministic property is *agreement*: for a batch
  of `n` messages under a fixed `(published, finalized_level)` state, the `i`-th
  verdict of `validate_batch` equals `validate` on the `i`-th message. Instantiate
  it over a batch that mixes, in one call, the cases the single-message tests
  already build: honest lines, a tampered line, a forged path, wrong
  coordinates, an honest `Proof_vecs`, a wrong `Proof_vecs`, a kind/content
  mismatch, an unknown-bundle level (`Unknown`) and an aged-out level
  (`Outdated`) — with more messages than
  `max_parallel_line_validation_tasks` so several lines share a bucket.
- **Why it matters here:** that single test would have caught item 1 (the
  tampered line raises instead of returning `Invalid`) and any future
  position-mapping regression in the split, neither of which any tezt test can
  reach.

---

## 3. Batching is hardcoded — no on/off switch, so no A/B on pqpark

- **Motivated by:** [zoda-agents.md](zoda-agents.md) §1 — the KZG node makes
  batching **configurable** and the ZODA port hardcodes it; "diverges from the KZG
  node" is a smell unless justified.
- **Current state:**
  - KZG: `config.batching_configuration : Disabled | Enabled {time_interval}`,
    exposed as the CLI arg `--batching-time-interval INT|"disabled"`
    (`src/lib_dal_node/cli.ml:699-720`), consumed at
    `src/lib_dal_node/daemon.ml:629-635` (the interval is passed to
    `Gossipsub.Worker.make` only when `Enabled`) and `775-785` (the batch hook is
    set only when `Enabled`). The single-message hook stays registered in both
    cases — required for the `Unknown` re-validation path.
  - ZODA: `~batching_interval` is passed unconditionally (`daemon.ml:1112`) and
    `set_batch` is called unconditionally (`daemon.ml:1132`). There is no
    corresponding field in `Configuration.t`
    (`src/lib_zodal_node/configuration.mli:37`) and no CLI arg.
- **Why it matters:** the switch is the cheapest way to *attribute* a live-net
  failure. Testing "is the batched path what puts attestation at 0?" today means
  editing `daemon.ml`, rebuilding and repushing an image, redeploying and
  soaking — slow, and the two arms of the experiment are **two different
  binaries**, so a difference is not attributable to batching alone. With the
  flag it is one image (`zodal-20260805-parallel`) and two pqpark deployments,
  `--batching-time-interval disabled` vs `100`:
  - "disabled" recovers ~90-100 % while "100" stays at 0 % → the defect is in
    `validate_batch`;
  - both stay at 0 % → the parallel path is **not** the cause, which is the more
    valuable outcome given the whole tezt suite is green.
  Beyond the current bug it is also the only way to *measure* what the
  parallelisation buys (validation CPU, latency) in an A/B on real hardware, and
  to turn it off in operation if a defect resurfaces.
- **Scope:** a field in `Configuration.t`, a cmdliner arg mirroring the KZG one,
  and making `~batching_interval` / `set_batch` conditional at `daemon.ml:1112`
  and `:1132`.
- **Caveats:** (i) this is a **diagnostic, not a fix** — if the defect is the
  missing exception guard (§1), the correction does not depend on this flag;
  (ii) reaching the pod requires an argument/config passthrough in the pqpark
  chart (the sweeps drive the node via `--set dalNode.…`) — to be checked in the
  pqpark repo, not here.

---

## Not tracked here

- **Arrival-before-publication ordering.** Lines that arrive before the L1
  publication is cached get `Unknown` and are re-validated by the heartbeat
  through the **single** hook (`src/lib_gossipsub/gossipsub_worker.ml:923-957`),
  not the batch one; and shards of one commitment can be split across two
  batches (`gossipsub_worker.ml:786`). Neither ordering is forced by any zodal
  test. Tracked as a tezt gap, not a parallelisation defect.
