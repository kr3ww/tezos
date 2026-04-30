# Authenticator-contract PoC — test plan

Companion to:

- `authenticator-contract-poc-spec.md` — current spec
- `authenticator-poc-and-contract-migration-handoff.md` — background
- `authenticator-smart-contract-replacement-analysis.md` — rationale

Tracks the test coverage strategy for the protocol-level authenticator-contract
PoC: a per-account on-chain authenticator KT1 with an `%authenticate_manager`
view that the protocol invokes during manager-op validation. The "built-in"
authenticator path (`Single_pk` / `Multiple_pks` stored directly in protocol
state) was removed in commits `2fc00067c39` and `6980b7f7c3f`; every account
now routes through an authenticator KT1, auto-originated on first reveal
(`cb2bf944781`) or by the activation-time walker (`a0858f5d385`).

---

## 0. Purpose and scope

**Target under test**

- The hook in `src/proto_alpha/lib_protocol/authenticator_contract.ml` that
  resolves an implicit account to its authenticator KT1 and invokes
  `%authenticate_manager` during validation, with a fixed gas cap and
  normalized errors.
- The reference Michelson contract at
  `src/proto_alpha/lib_protocol/contracts/authenticator.tz`. ABI pinned in
  `tezt/tests/authenticator_contract_fixtures/reg_authenticator_view_abi.tz.txt`.
- Activation-time migration walker (`authenticator_migration.ml`) that
  pre-originates an authenticator KT1 per implicit account.
- Auto-origination on first reveal for accounts created post-activation.
- Client/RPC paths: the `octez-client` key-management commands that submit
  `%set_keys` / `%add_key` / `%remove_key` calls, and the
  `get_chain_block_context_contract_authenticator` RPC.

**Explicitly out of scope**

- Performance benchmarking beyond the `test_bench_view_gas` baseline. The
  gas cap is fixed at 5_000 atomic-step gas (`e84f9364d0b`).
- Non-Alpha protocols.
- Long-running rollup E2E.

---

## 1. Test layers

| Layer | Framework | Location |
|---|---|---|
| Unit — hook, gas, encodings | Alcotezt / QCheck | `src/proto_alpha/lib_protocol/test/unit/` |
| Unit — client encoding, signing helpers | Alcotezt | `src/lib_client/test/` |
| Integration — node + client end-to-end | Tezt | `tezt/tests/authenticator_contract.ml` |
| Property — ABI and migration invariants | QCheck | co-located with units |
| Regression — golden files | Tezt | inside `authenticator_contract.ml` |

All Tezt tests register under the Alpha tag set:
`["alpha"; "authenticator"; "authenticator_contract"]`, plus topical tags
(e.g. `"contract"`, `"view"`, `"admin"`, `"end_to_end"`, `"regression"`).

---

## 2. Scenario coverage (integration suite)

The integration suite in `tezt/tests/authenticator_contract.ml` exercises the
unified authenticator-contract path. Each scenario pins the expected verdict,
the final RPC snapshot (balances, counters, reveal state, authenticator
storage), and the normalized error id on reject.

Scenario groups:

- **Single key:** `Reveal` (auto-originates the authenticator KT1), transfer.
- **Multi-key:** `add_key` / `remove_key` / `set_keys` via client commands
  that submit calls to the authenticator KT1; transfers with `--key-name`.
- **Edge cases:** counter mismatch, replay, self-transfer, removed-key
  signature rejection.

---

## 3. Protocol hook

### 3.1 Invocation site

- `test_hook_invoked_in_precheck` — assert the view runs during
  `validate_operation`. **gap**
- `test_hook_not_invoked_at_application` — fixed cap is charged at
  application; view not re-run. **gap**
- `test_hook_invoked_per_source_in_batch` — batched ops with distinct
  sources invoke the hook once per source, in order. **gap**
- `test_no_hook_for_non_manager_ops` — consensus, voting, DAL ops skip
  the hook. **gap**

### 3.2 Authenticator-KT1 resolution

- Default authenticator is auto-originated on first reveal
  (`cb2bf944781`). **landed** — exercised end-to-end by
  `test_add_key_then_transfer_with_new_key` and friends.
- `test_missing_authenticator_is_hard_error` — corrupt the mapping,
  expect a stable error id. **gap** — error id exists
  (`authenticator_contract.not_mapped`) but has no dedicated negative test.

### 3.3 Gas cap

- Fixed cap (5_000 atomic-step gas) charged at validation. **landed** —
  bench-driven baseline in `test_bench_view_gas`.
- `test_view_exceeds_cap_rejects_op` — view consuming > cap fails with
  `authenticator_contract.out_of_gas`. **gap**
- `test_cap_independent_of_remaining_block_gas` — cap reserved even on a
  near-full block. **gap**

### 3.4 Error normalization

The full set of normalized ids is pinned in `reg_protocol_error_ids.json`
and asserted by `test_protocol_error_ids_pin`. **landed** for the enum
itself; per-id behavioural canaries below are gaps:

- `test_failwith_in_view_maps_to_rejected` →
  `authenticator_contract.rejected`. **gap**
- `test_view_type_mismatch_is_protocol_violation` →
  `authenticator_contract.wrong_view_type`. **gap**
- `test_view_missing_is_protocol_violation` →
  `authenticator_contract.missing_view`. **gap**
- `test_runtime_error_in_view_maps_cleanly` →
  `authenticator_contract.unexpected_failure`. **gap**

### 3.5 Determinism and storage mutability

- `test_view_is_readonly` — view attempting `TRANSFER_TOKENS` /
  `SET_DELEGATE` fails. **gap** (the contract's view does not perform
  side-effects today, but no negative test pins the rule).
- **Same-block / intra-batch ordering — snapshot rule, pinned.**
  Two layers of constraint determine the testable scenario:
  (a) `validate.ml:400` makes `vi.ctxt` "the context at the beginning
  of the block or mempool", and (b) `validate.ml:3078` runs
  `Contract.check_counter_increment vi.ctxt source first_counter`
  against that same pre-block snapshot. Together (b) forbids two
  separate same-source manager operations from coexisting in one
  block — the second always fails the counter check — so the
  engineerable scenario is *one batch* with two contents. The hook
  checks the batch's signature once against pre-batch storage; apply
  then runs the contents in counter order. An auth-state-mutating
  content is therefore safe in any prefix position of a batch whose
  signature was validated for the whole batch.

  `test_intra_batch_remove_key_does_not_invalidate` (in
  `src/proto_alpha/lib_protocol/test/integration/operations/test_authenticator_same_block.ml`)
  pins this end-to-end: a single batch from bootstrap1 with Content 1
  = `%remove_key K` and Content 2 = self-transfer, signed once via
  `For_auth ("K", _)`. The view's `CHECK_SIGNATURE` against the
  pre-batch storage (where K is still registered) passes; apply
  removes K; the transfer applies. Bake succeeds, K is gone from
  storage, and the source's counter advanced by exactly two. **landed**
- Cross-source mutations are pinned by contract design, not a Tezt
  test: the canonical `%set_keys` / `%add_key` / `%remove_key` all
  enforce `SENDER = owner`, so an op from S2 cannot mutate S1's
  authenticator at all (covered by §4.3
  `test_set_keys_requires_owner`). No dedicated test needed.

---

## 4. Authenticator contract ABI

### 4.1 Interface shape

- `test_view_signature_abi_pin` — golden Michelson type for
  `%authenticate_manager`, diffed against
  `reg_authenticator_view_abi.tz.txt`. **landed**
- `test_structured_signature_input` — the protocol passes parsed
  `op_signature` (tagged: `Signature_alone` vs `For_auth(name, sig)`),
  not bytes-as-string. QCheck round-trip property. **gap**
- `test_unsigned_bytes_input` — bit-exact round-trip of the bytes the
  protocol forges into the view. **gap**

### 4.2 Reference Michelson contract

- `test_ref_contract_typechecks` — `.tz` typechecks under Alpha. **landed**
- `test_ref_contract_single_pk_accept` /
  `test_ref_contract_single_pk_reject_wrong_sig`. **landed**
- `test_ref_contract_multi_pk_by_name_accept` /
  `test_ref_contract_multi_pk_unknown_name_reject`. **landed**
- `test_ref_contract_bls_requires_proof` — **dropped.** The canonical
  contract's view runs `CHECK_SIGNATURE` on the stored `key`, which is
  algo-agnostic and does not require a PoP. The PoP requirement only
  applies to manager-key reveal (existing protocol behaviour, not
  authenticator-specific). See §6 for the settled scope.
- Encoding unambiguity — guaranteed by view input type
  `(or signature (pair string signature))`; no string overload possible.
  Pinned by `test_view_signature_abi_pin`. **landed**

### 4.3 Entrypoints (`%set_keys`, `%add_key`, `%remove_key`)

- `test_set_keys_replaces_full_list`. **landed**
- `test_set_keys_requires_owner` — non-owner rejected at the view's
  `SENDER` check. **landed**
- `test_set_keys_rejects_empty_list`. **landed**
- `test_set_keys_rejects_too_many_keys` — caps at MAX_KEYS = 10. **landed**
- `test_remove_key_last_key_rejected` — pins last-key removal policy.
  **landed**
- `test_add_key_duplicate_name_current_policy` — pins current behaviour:
  duplicate adds succeed but the original key wins on lookup. **landed**

Phase 4 added a key-name allowlist (`[a-zA-Z0-9_]`, length-bounded)
enforced on both client and on-chain sides. **landed** — covered by:

- `test_add_key_rejects_name_with_dot` /
  `test_add_key_rejects_overlong_name` /
  `test_remove_key_rejects_invalid_name` (client-side).
- `test_onchain_add_key_rejects_name_with_dot` /
  `test_onchain_add_key_rejects_overlong_name` /
  `test_onchain_add_key_rejects_empty_name` (on-chain).
- `test_both_paths_reject_same_bad_names` (parity).

---

## 5. Migration

Activation-time walker (`a0858f5d385`) pre-originates an authenticator KT1
per implicit account.

- Migration golden — `test_migration_output_pin` diffs the walker's output
  for a fixed fixture state against `reg_migration_output.json`. **landed**
- `test_migration_idempotence` — migrate twice, byte-identical storage.
  **gap**
- `test_migration_invariants` — count of authenticator KT1s after activation
  = count of accounts with non-default state; no orphans, no collisions.
  **gap**
- `test_migration_gas_cost_bound` — O(n) with a pinned constant. **gap**

---

## 6. Multi-key and BLS

**BLS scope decision (settled):**

- BLS is an in-scope algorithm for non-default authenticator entries.
- A BLS entry added via `add_key` is consumed only by the canonical
  view's `CHECK_SIGNATURE`, which is algo-agnostic and does **not**
  require a proof of possession.
- The PoP requirement (`Authenticator.check_bls_proof_for_manager_pk`,
  `apply_bls_proof_for_manager_pk`) fires at *manager-key reveal*
  time — i.e., when revealing a `tz4` source. That is existing
  protocol behaviour, not authenticator-specific, and is covered by
  the surrounding reveal-validation tests.
- Aggregate signatures are **not** supported by the wire format: the
  view's input type is `(or signature (pair string signature))` —
  single signature only. No aggregate path exists.

**Tests:**

- `test_multi_key_named_signature_roundtrip` — covered indirectly by
  `test_add_key_then_transfer_with_new_key` and the §4.2 view tests.
  **landed**
- `test_hook_signature_algo_canary_bls` — Ed25519 source, BLS
  non-default authenticator entry, transfer signed by the BLS key
  accepted by the hook end-to-end. Pins the no-proof path. **landed**
- §4.1 `prop_encoding_roundtrip` exercises BLS in its signature pool;
  the For_auth wire format is BLS-clean. **landed**
- BLS aggregate signatures: rejected by construction (wire format
  permits only one `signature` per `For_auth`). No dedicated test
  needed; the type system is the proof.

---

## 7. Consensus-key edge case

**Settled — non-issue.** The handoff (§4) flagged "initial consensus
key when registering as delegate no longer equals a single 'manager
key'". The worry didn't materialize: the PoC kept
`Storage.Contract.Manager` alongside the new
`Storage.Contract.Authenticator_contract`, so an account still has a
single canonical "manager pk" separate from the authenticator KT1's
`(name, pk)` list. `register_as_delegate` (`delegate_storage.ml:152-153`)
still reads from `Contract_manager_storage.get_manager_key` and uses
that to initialize the consensus key, exactly as pre-PoC. The
activation walker seeds the authenticator KT1 with `[("default",
manager_pk)]`, so on day one the `"default"` entry mirrors the
Manager storage; subsequent `%set_keys` calls can rotate
`"default"` to a different pk in the authenticator, but
`Storage.Contract.Manager` is unaffected — the protocol-level consensus
key (and any later `Update_consensus_key` op) lives in its own world.

No new test needed; existing pre-PoC delegate-registration coverage
(e.g. `test_baking.ml`, `test_consensus_key.ml`) already exercises
this path.

---

## 8. Mempool / prevalidation / application consistency

- `test_mempool_accepts_iff_application_accepts` — randomized ops; if the
  mempool accepts, application accepts (same error id on reject). **gap**
- `test_prevalidation_filters_before_gossip` — two-node tezt setup,
  invalid auth ops filtered before gossip. **gap**
- `test_reorg_does_not_change_auth_state_midflight` — small reorg across
  a block containing a `%set_keys`. **gap**

---

## 9. Client / RPC / tooling

- `get_chain_block_context_contract_authenticator` RPC. **landed** —
  exercised by the routing tests via the `assert_authenticator_is_validator`
  helper.
- Client commands `add key` / `remove key` / `set keys for` rebuilt as
  authenticator-KT1 calls (`b7b1d8c915b`). **landed** — exercised by the
  end-to-end tests and the §4.3 name-allowlist tests.

---

## 10. (Removed) Injector / mockup / sc rollup TODO-PA cleanup

Originally tracked the completion of `TODO-PA` markers for non-`Single_pk`
sources. After `2fc00067c39` (drop `Authenticator_repr.t`) and
`7de795dc8aa` (unify the hook), every account routes through the same
mechanism — no separate cases remain. A CI grep for `TODO-PA` in
`src/proto_alpha` and `src/lib_client` is the residual sanity check.

---

## 11. Adversarial / security

**Design constraint** (`authenticator_contract.ml:50-80`): the v17
protocol environment exposes `'err trace` as abstract, so the hook
cannot inspect what kind of interpreter error fired. Every interpreter
failure (FAILWITH, OOG, runtime) is wrapped under the umbrella
`authenticator_contract.rejected`; the finer-grained ids
(`out_of_gas`, `unexpected_failure`, `missing_script`,
`wrong_view_type`) are reserved but unreachable until the env exposes
trace-find. And since `fe7230075ff` dropped the opt-in path, every
account's KT1 is auto-originated from the canonical template — there
is no engineerable way to install an adversarial KT1 in a Tezt sandbox.

What this leaves writable today — engineer rejections that go through
the hook end-to-end and pin the canonical contract's `FAILWITH` text
reaches the user. The umbrella id's *existence* is separately pinned
by `test_protocol_error_ids_pin`; client-side error rendering tends to
surface only the leaf FAILWITH at simulation time, so these tests
match the FAILWITH literal:

- `test_hook_emits_rejected_on_unknown_key_name` — wallet alias not
  registered on chain; the view's `FAILWITH "authenticator:
  unknown_key_name"` is asserted in the client's error output.
  **landed**
- `test_hook_emits_rejected_on_wrong_signature` — engineered sig
  mismatch via force-overwriting a wallet alias's secret key after the
  on-chain entry has fixed the public key; view's `FAILWITH
  "authenticator: bad_signature"` is asserted. **landed**
- `test_hook_signature_algo_canary` — multi-algo smoke pinning that
  the view's `CHECK_SIGNATURE` accepts a Secp256k1 signature through
  the hook (Ed25519 covered implicitly by bootstrap accounts). True
  signature-malleability belongs at the lib_crypto unit layer; the
  Tezos wire format is canonical and `octez-client sign bytes` does
  not produce non-canonical variants. **landed**
- `test_replay_protection_unchanged` — counter replay rejected.
  **landed** (`test_counter_replay_rejected` and
  `test_counter_gap_rejected`).

Blocked on an env-version bump exposing trace inspection:

- `test_view_with_infinite_loop` → `out_of_gas`. **blocked**
- `test_view_with_transfer_tokens_rejected` →
  `unexpected_failure`. **blocked**
- `test_view_with_wrong_return_type` → `wrong_view_type`. **blocked**

Blocked on a re-introduced opt-in path for installing a non-template
authenticator KT1:

- `test_view_missing` → `missing_view`. **blocked**
- `test_malformed_view_input` — moot: the view input is forged by the
  protocol from already-parsed material; users cannot supply a
  malformed Michelson value. **n/a**

### 11.1 Confirmed: non-default-key takeover via per-op shape dispatch

`test_subkey_takeover_via_set_keys_then_legacy_signing` (in
`src/proto_alpha/lib_protocol/test/integration/operations/test_authenticator_subkey_takeover.ml`)
**confirms** the hypothesis "the PoC dispatches on signature shape
per-op, so an attacker who briefly adds a key, signs a legacy
envelope, then removes the key could roll the account's auth back to
single-key." **landed**

Mechanics:
- The canonical authenticator contract maps `Signature_alone` (the
  legacy envelope) to a lookup on the reserved name `"default"`, and
  `For_auth(n, _)` to a lookup on `n`. Per-op dispatch.
- Admin entrypoints (`%set_keys` / `%add_key` / `%remove_key`) gate
  on `SENDER = owner`, where `SENDER` inside an entrypoint call is
  the source of the manager op. So whoever can sign a manager op
  from the source also passes the `SENDER` check inside admin
  entrypoints — the contract makes no distinction between the
  "default" entry and any other named entry.

Threat model. Bob generates his own keypair locally and keeps
`bob_sk` private. Bob sends only `bob_pk` to Alice for some
legitimate purpose (co-signing, delegated action). Alice calls
`%add_key` on her authenticator KT1 to register `("evil", bob_pk)` —
Alice never sees `bob_sk`. From this point on, Bob can sign manager
operations from Alice's source via `For_auth ("evil", _)` using
`bob_sk`; that's the arrangement Alice intended.

Attack. Bob signs a manager op from Alice's source under
`For_auth ("evil", _)` whose content calls `%set_keys` with
`[("default", bob_pk)]`. The hook validates Bob's signature against
the pre-batch storage where `"evil" -> bob_pk` is registered; the
call applies; Alice's authenticator becomes `[("default", bob_pk)]`
— Alice's original pk is gone, and the `"evil"` entry is gone with
it (set_keys replaces the whole list). From the next block on, Bob
signs manager ops from Alice's source via `Signature_alone` using
`bob_sk`; the hook dispatches the legacy envelope to `"default"`,
which is Bob's pk now; `CHECK_SIGNATURE` passes.

Implication: under the current PoC, **every non-default named key
is fully owner-equivalent for admin operations**. There is no
spend/admin permission tier on entries. Granting a non-default key
to a less-trusted party hands them the ability to permanently take
over the account, even after the original owner "removes" the
temporary key — by the time removal is attempted, the whole key
list has already been replaced. Whether this is the intended
security model is a spec question; this test pins the observed
behaviour so any future defensive change (reserved-`"default"`
slot, admin / spend permission tiers, coupling `Signature_alone` to
`Storage.Contract.Manager` rather than the mutable `"default"`
entry) flips its outcome and surfaces the break.

---

## 12. Property tests (QCheck)

- `prop_encoding_roundtrip` — `For_auth` wire-format round-trip
  (`Authenticator.encode_sig_multiple_pks` and
  `decode_sig_multiple_pks` form an identity on `(key_name, signature)`
  pairs whose `key_name` does not contain the `.` separator), plus an
  adversarial property pinning that names containing `.` are rejected
  by the decoder. **landed** — `test_authenticator_encoding.ml` in
  `proto_alpha/lib_protocol/test/pbt/`. Sampled across Ed25519,
  Secp256k1, P256, and BLS signatures.
- `prop_migration_fixed_point` — migrate twice, storage unchanged. **gap**
- `prop_gas_cap_invariant` — random validator programs:
  `consumed ≤ cap + ε`. **gap**

---

## 13. Regression (golden files)

In `tezt/tests/authenticator_contract_fixtures/`:

- `reg_authenticator_view_abi.tz.txt` — Michelson view type. **live**,
  asserted by `test_view_signature_abi_pin`.
- `reg_protocol_error_ids.json` — 14 normalized error ids spanning
  `authenticator.*`, `authenticator_contract.*`, `validate.operation.*`,
  and `contract.previously_revealed_key`. **live**, asserted by
  `test_protocol_error_ids_pin`.
- `reg_migration_output.json` — walker output on the fixture state.
  **live**, asserted by `test_migration_output_pin`.

Diff fails CI; updating a golden requires an MR that references the
fixtures README.

---

## 14. Current status

| Area | Status | Where |
|---|---|---|
| Reference contract ABI | landed | `authenticator.tz`, `reg_authenticator_view_abi.tz.txt`, `test_view_signature_abi_pin` |
| Contract typecheck + view accept/reject | landed | §4.2 (12 tests) |
| Admin entrypoints + name allowlist | landed | §4.3 (9 tests + 7 name-validation tests) |
| Hook wired into validation | landed | `7de795dc8aa`, exercised E2E by §9 routing tests |
| Auto-origination on reveal | landed | `cb2bf944781` |
| Activation-time migration walker | landed | `a0858f5d385`, `test_migration_output_pin` |
| Error enum frozen + diff-tested | landed | 14 ids, `test_protocol_error_ids_pin` |
| Gas cap | landed | 5_000 atomic-step (`e84f9364d0b`), `test_bench_view_gas` |
| Authenticator RPC | landed | `get_chain_block_context_contract_authenticator` |
| Hook invocation-site assertions (§3.1) | gap | — |
| Adversarial: rejected-umbrella canaries (§11) | landed | unknown name, wrong sig, Secp256k1 algo canary |
| Adversarial: per-id canaries (§11 `out_of_gas` / `unexpected_failure` / `wrong_view_type`) | blocked | env-v17 trace abstract; needs env bump |
| Adversarial: `view_missing` / `malformed_view_input` | blocked or n/a | needs opt-in path; user cannot supply forged view input |
| Mempool/application consistency (§8) | gap | — |
| Same-block / intra-batch ordering (§3.5) | landed | `test_intra_batch_remove_key_does_not_invalidate` (protocol integration test); validate.ml:3078 forbids the two-separate-ops variant by design |
| Encoding round-trip (§12 `prop_encoding_roundtrip`) | landed | `test_authenticator_encoding.ml` in `proto_alpha/lib_protocol/test/pbt/` |
| Migration idempotence + invariants (§5) | gap | walker landed, properties not yet |
| BLS scope (§6) | settled | non-default BLS entries supported via `CHECK_SIGNATURE` (no PoP); aggregates rejected by wire format; canary `test_hook_signature_algo_canary_bls` |
| Consensus-key edge case (§7) | settled — non-issue | PoC kept `Storage.Contract.Manager`; `register_as_delegate` unchanged |
| Non-default-key takeover (§11.1) | confirmed | every non-default named key is fully owner-equivalent for admin entrypoints; `test_subkey_takeover_via_set_keys_then_legacy_signing` |

Test count today: 32 in `authenticator_contract.ml` (Tezt) + 1 pbt
binary (`test_authenticator_encoding`, two QCheck properties) + 2
protocol integration tests
(`test_authenticator_same_block`, intra-batch ordering pin;
`test_authenticator_subkey_takeover`, non-default-key takeover
confirmation; the file name kept as `subkey_takeover` since the test
already shipped under that name).

---

## 15. Running tests

```bash
# Unit tests (fastest)
make test-unit-alpha

# All authenticator-contract Tezt tests
dune exec tezt/tests/main.exe -- authenticator authenticator_contract

# Single file
dune exec tezt/tests/main.exe -- --file authenticator_contract.ml
```

---

## 16. Entry and exit criteria

**Entry — start testing when:** the PoC branch builds with
`make octez-layer1`, the hook is wired into the validation path, the
reference contract typechecks, and the migration walker runs on a fresh
sandbox. All of these are true today.

**Exit — "PoC works correctly" when:**

- Error-enum golden file stable across one MR review cycle.
- The §11 canaries that are not blocked on env-version trace inspection
  are green (the rejected-umbrella canaries — landed).
- Migration property tests (idempotence + invariants) pass on random
  states ≥ 10 000 accounts.
(All scope decisions settled: §6 BLS, §7 consensus-key.)

---

## 17. Traceability — handoff open questions → tests

| Question (handoff §4) | Pinning test(s) |
|---|---|
| Initial consensus key for delegate registration | §7 settled — `Storage.Contract.Manager` unchanged by PoC; `register_as_delegate` flow is pre-PoC |
| Multi-key separator / encoding ambiguity | §4.1 `test_view_signature_abi_pin` (landed); §4.1 `test_structured_signature_input`, §12 `prop_encoding_roundtrip` (gaps) |
| Same-block ordering of authenticator-state mutations | §3.5 `test_intra_batch_remove_key_does_not_invalidate` (landed; the two-separate-ops variant is forbidden by `validate.ml:3078`); cross-source case settled by `SENDER = owner` |
| Migration automatic vs per-account script | §5 `test_migration_output_pin` (landed); idempotence + invariants (gaps) |
| Gas-cap semantics (fixed charge, not re-run at application) | §3.3 `test_bench_view_gas` (landed); §3.1 `test_hook_not_invoked_at_application` (gap) |
| Error normalization surface | §3.4 / §13 `test_protocol_error_ids_pin` (landed); per-id canaries §11 (gaps) |
