# ZODA POC — agent rules

Operative, load-bearing rules for agents working on the post-quantum DAL (ZODA)
PoC. Loaded automatically via an `@`-import from the repo-root `CLAUDE.md` on the
ZODA branch family. This is **not** the plan — the plan (`HLP-pq-dal-zoda.md`,
`implementation-plan.md`) is reference narrative; this is the short list of things
you must actually do. Keep it short; move explanations to the plan or a note.

## 1. Faithful-sibling discipline (the profile lesson)

The ZODA node (`src/lib_zodal_node`, `src/bin_zodal_node`) and the ZODA protocol
paths in `proto_alpha` are **faithful siblings of the KZG DAL implementation**
(`src/lib_dal_node`, the KZG `Dal_*` protocol paths). *"Duplicate, don't replace"*
(HLP strategy note) governs not just the crypto/repr types but the node's
**operational model** — profiles, subscription semantics, arrival-driven verdicts,
window sizing.

- Before building **any new capability**, locate the KZG equivalent first and
  either **mirror it** (duplicate the mechanism) or **name the divergence** in the
  commit message. Re-inventing a mechanism the KZG side already has — in a subtly
  different way — is the failure mode that cost ~20 commits on the profile /
  subscription / window-sizing path. "Diverges from the KZG node" is a smell, not
  a design choice, unless justified.
- KZG anchors for the **remaining** steps:
  - Step 11 traps / step 12 denounce → the KZG `Dal_entrapment_evidence` path in
    `proto_alpha` and trap detection in `src/lib_dal_node`.
  - Step 13 amplification → the KZG observer / reconstruction path in
    `src/lib_dal_node`.
  - Steps 14–15 page proofs / refutation → KZG `Dal_page_proof` + `History`
    through the refutation game (`sc_rollup_*`).
- **The rollup-node DAL path is ported to ZODA (KZG→ZODA).** The rollup-node stack
  treats the DAL commitment as a crypto-agnostic opaque byte blob
  (`Octez_smart_rollup.Dal.Commitment` = `bytes`) and carries the publish argument
  as an opaque per-protocol payload; each protocol plugin (de)serializes its own
  commitment/payload in `sc_rollup_proto_types.ml` / `sc_rollup_injector.ml`. Both
  consuming (`test_rollup_consumes_dal_page` in `zodal.ml`) and publishing
  (Etherlink `dal_sequencer.ml` on Alpha) run against the ZODA node.
- The node↔baker↔protocol attestation contract and the two attestability layers
  (per-delegate node verdict vs. protocol aggregate threshold) are pinned in
  [attestation-interface.md](attestation-interface.md) — read it before touching
  the attest path; do not reconstruct that distinction from scratch.

## 2. A permissive default is a stub — book it

The day-1 stub ledger tracks `NotYetImplemented`. It must **also** cover
*permissive defaults*: any behavior simpler or more permissive than production that
passes only because the test setup is easy. These are more dangerous than
`NotYetImplemented`, because tests stay green.

- The canonical example that bit us: the "first-e2e shortcut" (full slot-0
  subscription + node-global verdict — see the note in
  `attestation-interface.md`). It survived ~20 commits because at the default
  `dal_topic_coverage = 8` every delegate is assigned the *full* topic set, so a
  subscribe-to-everything node and a correctly-profiled attester are
  indistinguishable in tests.
- Rule: every permissive default **names the step that removes it**, and — where
  possible — a test uses parameters under which the shortcut would **fail** if it
  were still active (see §3).

## 3. Make the mechanism observable in tests

- **Test the real production path when feasible.** The DAL attestation bug lived
  in the baker daemon's monitor-attestable-slots worker, which synchronous
  `octez-client bake --dal-node-endpoint` bypasses. Prefer driving attestation
  with a real `octez-baker` daemon (as in `zodal.ml`'s daemon variants).
  **But** `bake_for --dal-node-endpoint` is legitimate and sometimes preferable:
  daemon setup is slower and can be flaky (round/timestamp stalls on old-genesis
  chains). When you fall back to `bake_for`, **state it explicitly** in the test
  and commit message and note **which daemon-only path is therefore not covered**.
- **Use parameters that make a subset/selection mechanism visible.** At the
  saturating default (`dal_topic_coverage = 8`, small nets) every delegate holds
  the full topic set, so per-role subscription is untestable. Test selection logic
  with `dal_topic_coverage` low enough that a delegate's assignment is a strict
  subset (the fix used `k = 4` → 52 < 64), never the convenient default.

## 4. Observability is a step deliverable

A network-visible verdict, and any node→baker hand-off, is logged at **Notice**
from the step that creates it — not promoted to Notice later during a live-net
fire drill. Diagnosing the empty DAL bitset stalled purely because the per-delegate
verdict was at Debug.

## 5. Verify after every change: rebuild, refresh binaries, run tests

Tezt resolves `octez-*` as `./octez-*` relative to the worktree root, so a **stale
binary silently masks or alters behavior**. After every change:

1. Build the affected targets (`dune build`, or `make octez-dal-node` etc.).
2. **Refresh the repo-root binaries tezt uses** — in particular `./octez-dal-node`
   is the **ZODA** node (`src/bin_zodal_node/main.ml`), not the KZG one:
   `dune build _build/install/default/bin/<b> && cp -f _build/install/default/bin/<b> ./<b>`
   for `octez-node`, `octez-client`, `octez-admin-client`, `octez-dal-node`.
3. Run the ZODA unit tests under the dirs you touched:
   `dune runtest src/lib_crypto_zodal src/lib_zodal_node` and the ZODA `dal_*` /
   committee tests in `src/proto_alpha/lib_protocol/test/unit/`.
4. Run the ZODA integration tests:
   `dune exec tezt/tests/main.exe -- --file zodal.ml [<tag>]`.

Sandbox specifics (AF_UNIX blocked, read-only `/run/user`): prefix with
`TMPDIR=/tmp/claude/zt XDG_RUNTIME_DIR=/tmp/claude/zt
TZ_SCHEDULE_KIND=EXTENDED_VALIDATION_TESTS` (forces `--singleprocess`), and build
sandbox parameters once with `dune build @copy-parameters`. A change is not "done"
until the build is green and the relevant zodal tezt + unit tests pass.
