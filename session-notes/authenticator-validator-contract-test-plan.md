# Authenticator validator-contract PoC — test plan

Companion to `authenticator-poc-and-contract-migration-handoff.md` (§2) and
`authenticator-smart-contract-replacement-analysis.md`. Describes the tests
needed to assert the **smart-contract PoC** — a protocol hook that invokes a
Michelson **validator contract** to decide manager-operation validity —
behaves correctly and stays at parity with the built-in authenticator.

---

## 0. Purpose and scope

**Target under test**

- Protocol hook in `proto_alpha`: `tz1 → validator contract` resolution, view
  invocation at validation/prevalidation, fixed gas cap, error normalization.
- Reference Michelson validator contract reproducing the PoC's
  `Single_pk` / `Multiple_pks` rules (including BLS proof handling).
- Migration from built-in-authenticator state to validator-contract state at
  protocol activation.
- Client/RPC and tooling paths that touch the new interface.

**Explicitly out of scope**

- Performance benchmarking (run `octez-snoop` separately once the gas model is
  frozen).
- Non-Alpha protocols (PoC is Alpha-only; frozen snapshots must not change).
- Long-running DA / rollup end-to-end networks.

---

## 1. Test layers

| Layer | Framework | Location |
|---|---|---|
| Unit — hook, gas, encodings | Alcotezt / QCheck | `src/proto_alpha/lib_protocol/test/unit/` |
| Unit — client encoding, signing helpers | Alcotezt | `src/lib_client/test/` |
| Integration — node + client end-to-end | Tezt | `tezt/tests/authenticator_validator.ml` |
| Property — ABI and migration invariants | QCheck | co-located with units |
| Regression — golden files | Tezt | `tezt/tests/authenticator_validator_golden.ml` |

All new Tezt tests register under the Alpha tag set:
`["alpha"; "authenticator"; "validator_contract"]`, plus one of
`["unit"; "integration"; "property"; "regression"]`.

---

## 2. Scenario coverage (integration suite)

The integration suite in `authenticator_validator.ml` exercises the
validator-contract path across the scenario groups below. Each scenario
pins the expected verdict, the final RPC snapshot (balances, counters,
reveal state, validator storage), and the normalized error id on reject.

Scenario groups (one Tezt file per group):

- Single key: `Reveal`, transfer, `Update_authenticator`.
- Multi-key: `set_multiple_keys_for`, `add_key`, `remove_key`, transfer
  with `--key-name`.
- BLS keys: reveal with proof, sign and validate.
- Edge cases: counter mismatch, insufficient balance, self-transfer,
  reveal-then-update in the same batch.

---

## 3. Protocol hook — unit and integration

### 3.1 Invocation site

- `test_hook_invoked_in_precheck` — instrument the view runner with a test
  counter; craft a manager op and assert the counter increments during
  `validate_operation`, not later.
- `test_hook_not_invoked_at_application` — the v1 design charges a fixed cap
  at application; assert the view is not re-run.
- `test_hook_invoked_per_source_in_batch` — batched ops with distinct sources
  invoke the hook once per source, in order.
- `test_no_hook_for_non_manager_ops` — consensus, voting, and DAL ops do
  not touch the hook.

### 3.2 Contract resolution

- `test_default_validator_for_unrevealed_tz1` — an unrevealed tz1 resolves to
  a default validator that accepts one pk matching the tz1 hash (emulates
  current reveal-single-key semantics).
- `test_user_validator_after_set_keys` — `set_keys` via manager call updates
  the mapping; subsequent ops go through the user-installed contract.
- `test_missing_validator_is_hard_error` — forge a state where a tz1 maps to
  an address with no code: stable error id, not a panic.
- `test_validator_address_is_stable_per_account` — installing and reinstalling
  the same validator yields the same address (important for RPC stability).

### 3.3 Gas cap

- `test_fixed_cap_charged_at_validation` — cap is charged regardless of actual
  view consumption; fee computation is stable across view costs under the cap.
- `test_view_exceeds_cap_rejects_op` — view consuming > cap fails with
  `Authenticator_gas_exhausted`, not raw `Gas_limit_too_high`.
- `test_cap_independent_of_remaining_block_gas` — a nearly-full block still
  reserves the cap for the hook.
- `test_cap_not_charged_twice` — reveal-as-validator-call does not pay the cap
  twice (once for envelope, once for the call).

### 3.4 Error normalization (stable enum)

- `test_failwith_in_view_maps_to_auth_rejected` — any `FAILWITH` in the view
  maps to a single stable id (e.g. `Authenticator_rejected`); the payload is
  exposed as diagnostic only.
- `test_view_type_mismatch_is_protocol_violation` — wrong view return type →
  distinct id (`Authenticator_protocol_violation`).
- `test_view_missing_is_protocol_violation` — contract lacks
  `%validate_manager` view → distinct stable id.
- `test_runtime_error_in_view_maps_cleanly` — division by zero, malformed
  inputs etc.: normalized id, no node panic.

**Golden file:** `tezt/tests/authenticator_validator_errors.json` — every id
the hook can emit. Any change to the enum requires an MR that diffs this
file.

### 3.5 Determinism and storage mutability

- `test_view_is_readonly` — view attempting `TRANSFER_TOKENS` or
  `SET_DELEGATE` fails at typecheck or at invocation; op is rejected.
- `test_same_block_ordering_does_not_invalidate` — block `[op_A from S;
  op_B updates S's validator]`: pin the chosen rule (v1 mutation-order) and
  test both orderings explicitly.
- `test_cross_source_mutations_are_independent` — `op_A from S1` is not
  influenced by `op_B from S2` updating S1's validator in the same block.

---

## 4. Validator contract ABI

### 4.1 Interface shape

- `test_view_signature_abi` — golden Michelson type string for the
  `%validate_manager` view.
- `test_structured_signature_input` — protocol passes parsed `op_signature`
  (tagged: `Signature_alone` vs `For_auth` with named key), not
  ambiguous bytes-as-string. QCheck round-trip: any well-formed
  `op_signature` → Michelson representation → OCaml is identity.
- `test_unsigned_bytes_input` — protocol forges unsigned op bytes once and
  hands the same bytes to the view; bit-exact round-trip.

### 4.2 Reference Michelson validator

- `test_ref_contract_typechecks` — `.tz` file typechecks under the Alpha
  typechecker.
- `test_ref_contract_single_pk_accept` / `..._reject_wrong_sig`.
- `test_ref_contract_multi_pk_by_name_accept` / `..._unknown_name_reject`.
- `test_ref_contract_bls_requires_proof` — BLS key without proof → reject.
- `test_ref_contract_encoding_is_unambiguous` — multi-key material is a
  structured pair, not the `multiple_keys.<name>.<sig>` string; property
  test shows no input string collides with the legacy "b58check else
  For_auth" rule.

### 4.3 Entrypoints (`%set_keys`, `%add_key`, `%remove_key`)

Run each twice: (a) as a direct manager call through the node, (b) as a
Michelson call in a simulator. Final storage must match.

- `test_set_keys_replaces_full_list`.
- `test_add_key_duplicate_name_rejected`.
- `test_remove_key_last_key_policy` — pins the PoC's chosen rule (reject
  removing the last key, or accept-and-freeze).
- `test_set_keys_requires_current_authorization` — an unauthorized call fails
  inside the validator, not at the protocol envelope.

---

## 5. Migration at protocol activation

- `test_migration_single_pk_preserved` — legacy `Single_pk` accounts keep
  spending semantics; an op crafted pre-activation validates post-activation.
- `test_migration_multi_pk_preserved` — `Multiple_pks` state translates to
  the default validator's storage with identical `(name, pk)` list and
  metadata.
- `test_migration_idempotence` — migrating twice yields byte-identical
  storage (property test across random starting states).
- `test_migration_invariants` — post-activation, count of validator contracts
  = count of accounts with non-default authenticator state; no orphaned
  contracts; no address collisions.
- `test_migration_gas_cost_bound` — migration cost is O(n) with a pinned
  constant; regressions beyond a threshold fail the test.

---

## 6. Multi-key and BLS

- `test_multi_key_named_signature_roundtrip` — each key name round-trips
  through structured encoding; ops signed with an absent name rejected.
- `test_multi_key_concurrent_updates` — two updates in the same block:
  last-writer semantics documented and tested.
- `test_bls_proof_on_reveal` — BLS reveal without proof → stable reject id.
- `test_bls_aggregate_unsupported_in_v1` — aggregate signatures explicitly
  rejected until spec'd (pins the scope of v1).

---

## 7. Consensus-key edge case

Pins the open question from handoff §4 ("initial consensus key on delegate
registration").

- `test_register_delegate_requires_explicit_consensus_key` — registration
  without naming a consensus key fails with a dedicated error.
- `test_register_delegate_with_reserved_default_name` — if the design
  reserves a `default` name in authenticator state, registration succeeds
  iff that name is present.
- `test_consensus_key_rotation_via_validator` — rotation goes through a
  validator entrypoint; checks mainnet-like flow.

Both variants of the first two tests are written so the wrong rule fails
visibly once the design is frozen.

---

## 8. Mempool / prevalidation / application consistency

- `test_mempool_accepts_iff_application_accepts` — QCheck 1000 randomized
  ops: if the mempool accepts, application accepts (same error id on
  reject).
- `test_prevalidation_filters_before_gossip` — invalid auth ops are filtered
  before gossip (two-node tezt setup).
- `test_reorg_does_not_change_auth_state_midflight` — small reorg across a
  block containing `set_keys`; final state matches the winning chain.

---

## 9. Client / RPC / tooling

- `test_rpc_get_validator_address` —
  `GET /chains/.../contracts/<tz1>/validator` returns the mapped KT1 or the
  default sentinel.
- `test_rpc_get_validator_storage_view` — standard contract storage RPCs
  return the expected `(name, pk)` list.
- `test_client_set_keys_cli` — `octez-client set keys for tz1... name=k1=pk1
  name=k2=pk2` builds and signs a manager call to the validator.
- `test_client_transfer_key_name` — `--key-name k2` selects the right
  structured signature; default rule without `--key-name` is pinned.
- `test_client_reveal_legacy_still_works_in_migration_window` — legacy
  reveal is accepted and routed through the default validator.

---

## 10. Injector / mockup / rollup (remove `TODO-PA`)

The handoff notes `TODO-PA` / `assert false` in these paths for
non-`Single_pk` sources. These tests lock behaviour and are the exit
criterion for removing the markers.

- `test_injector_multi_key_source` — operation injector signs with a named
  key through the new path; no `assert false`.
- `test_mockup_validator_stub` — mockup uses an in-memory validator
  equivalent to the Michelson reference; equivalence test drives both and
  compares.
- `test_sc_rollup_node_manager_multi_key` — rollup node's manager-op signing
  works with `Multiple_pks` sources.

CI grep assertion once exit criterion reached:
`! grep -rn "TODO-PA\|assert false" src/proto_alpha src/lib_client`.

---

## 11. Adversarial / security

- `test_validator_with_infinite_loop` — gas cap terminates it; op rejected;
  node stays responsive.
- `test_validator_tries_to_call_another_contract` — call opcodes typecheck-
  fail or runtime-fail cleanly.
- `test_validator_reads_unrelated_big_map` — behaviour per spec (allowed or
  not — pin it).
- `test_malformed_signature_envelope` — fuzzed `op_signature` bytes never
  panic the node; always produce a stable error id.
- `test_replay_protection_unchanged` — counter replay rejected after
  validator swap.
- `test_signature_malleability` — BLS / Ed25519 / Secp256k1 malleability
  canaries.

---

## 12. Property tests (QCheck)

- `prop_encoding_roundtrip` — `op_signature` OCaml ↔ Michelson input.
- `prop_migration_fixed_point` — migrate, then migrate again; storage
  unchanged.
- `prop_gas_cap_invariant` — random validator programs: `consumed ≤ cap +
  ε` where ε is the normalization overhead.

---

## 13. Regression (golden files)

- `reg_protocol_error_ids.json` — every id the hook emits.
- `reg_validator_view_abi.tz.txt` — Michelson view type.
- `reg_migration_output.json` — migration output for a fixed fixture state.

Diff fails CI; updating a golden requires an MR that references this file.

---

## 14. Readiness tiers — what can be written when

Tests in this plan have different dependencies on the PoC itself. Grouping
them by what they need unblocks parallel test-writing work before the hook
lands.

| Tier | Blocker | Sections |
|---|---|---|
| **A. Writable + runnable today** | nothing — builds on the existing built-in authenticator PoC | Scenario harness and scenario groups (§2); multi-key / BLS behavioural tests (§6); existing client CLI tests (§9 `test_client_set_keys_cli`, `test_client_transfer_key_name`); the three §11 cases that touch the current decoder (`test_malformed_signature_envelope`, `test_replay_protection_unchanged`, `test_signature_malleability`); regression golden-file *scaffolding* with placeholder fixtures (§13) |
| **B. Writable once the Michelson ABI is pinned** | a decision on view shape and structured inputs — no OCaml work | Reference `.tz` contract and typecheck test (§4.2); simulator-driven entrypoint tests (§4.3); golden view-type file (§4.1 `test_view_signature_abi`, §13 `reg_validator_view_abi.tz.txt`); encoding round-trip property (§4.1 `test_structured_signature_input`, §12 `prop_encoding_roundtrip`) |
| **C. Writable once the error enum is pinned** | naming decision | Error-enum golden file (§3.4, §13 `reg_protocol_error_ids.json`); error-mapping test *skeletons* asserting named ids (running requires the hook) |
| **D. Writable with thin OCaml stubs** | empty modules in `proto_alpha` (e.g. `let resolve _ = assert false`, test-only hook counter) so `dune build` passes; tests land as xfail / `Test.skip` | Hook invocation-site (§3.1); `tz1→validator` resolution (§3.2); gas cap (§3.3); determinism / readonly-view (§3.5); parameterized consensus-key tests with both branches (§7) |
| **E. Waits on real implementation** | hook wired in, migration code landed, RPCs added, injector/mockup/rollup retargeted | Migration tests and `prop_migration_fixed_point` (§5, §12); mempool/application consistency retargeted (§8); new validator RPCs (§9 `test_rpc_get_validator_*`, `test_client_reveal_legacy_*`); injector/mockup/rollup exit-criterion tests (§10); adversarial hook canaries — infinite-loop, cross-contract call, big-map read (§11) |

Recommended ordering:

1. Land Tier A now — the harness has the longest lead time and is reusable
   regardless of later design choices.
2. Freeze the Michelson ABI and error enum next; that unblocks Tiers B and
   C with zero protocol changes.
3. Merge OCaml stubs for the hook module early so Tier D compiles and
   appears in CI as xfails — making the remaining work visible.
4. Tier E tracks the PoC itself and converts xfails to green.

A useful side-effect: after Tier B lands, the reference Michelson contract
exists standalone, so the hook implementation (Tier E) has a runnable
oracle to develop against.

---

## 15. Running tests

```bash
# Unit tests (fastest)
make test-unit-alpha

# All validator-contract Tezt tests
dune exec tezt/tests/main.exe -- authenticator validator_contract

# Single file
dune exec tezt/tests/main.exe -- -f authenticator_validator.ml
```

Test file headers follow the repo convention (Component / Invocation /
Dependencies / Subject).

---

## 16. Entry and exit criteria

**Entry — start testing when:**

- PoC branch builds with `make octez-layer1`.
- Hook is wired into the validation path.
- Default validator compiles and typechecks.
- `%set_keys` / `%add_key` / `%remove_key` entrypoints exist.
- Migration stub runs on an empty sandbox.

**Exit — "PoC works correctly" when:**

- Error-enum golden file stable across one MR review cycle.
- No `TODO-PA` or `assert false` in touched paths (CI grep).
- Migration property tests pass on random states of ≥ 10 000 accounts.
- Gas-cap adversarial tests do not panic the node.
- Each open question in handoff §4 is pinned by ≥ 1 test (see §17).

---

## 17. Traceability — handoff open questions → tests

| Question (handoff §4) | Pinning test(s) |
|---|---|
| Initial consensus key for delegate registration | §7 `register_delegate_*` |
| Multi-key separator / encoding ambiguity | §4.1 `structured_signature_input`, §4.2 `ref_contract_encoding_is_unambiguous`, §12 `prop_encoding_roundtrip` |
| injector / mockup / sc rollup for non-`Single_pk` | §10 |
| Same-block ordering of validator-state mutations | §3.5 `same_block_ordering_does_not_invalidate`, `cross_source_mutations_are_independent` |
| Migration automatic vs per-account script | §5 `migration_invariants`, `migration_idempotence` |
| Gas-cap semantics (fixed charge, v1 not re-run at application) | §3.3, §3.1 `hook_not_invoked_at_application` |
| Error normalization surface | §3.4 + golden file |
