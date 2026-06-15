# Authenticator contract — regression fixtures

Regression goldens listed in
`session-notes/authenticator-contract-test-plan.md` §13. Each is
diffed against live state by a Tezt scenario in
`tezt/tests/authenticator_contract.ml`; updating a fixture requires
the same MR to update the test source it pins.

| File | Pins | Test |
|---|---|---|
| `reg_authenticator_view_abi.tz.txt` | The Michelson view name and the input/output types of `%authenticate_manager`. Drift in either direction is an ABI break. | `test_view_signature_abi_pin` |
| `reg_protocol_error_ids.json` | The sorted set of source-level error ids registered under the `authenticator.*` and `authenticator_contract.*` namespaces. Catches accidental adds/removes/renames. | `test_protocol_error_ids_pin` |
| `reg_migration_output.json` | The originated KT1 + storage (owner + named pk list) for each of the 5 bootstrap accounts after activation-time migration. Catches drift in the origination-nonce sequence, seed-keys policy, or storage shape. | `test_migration_output_pin` |

The reference authenticator contract itself lives at
`src/proto_alpha/lib_protocol/contracts/authenticator.tz` alongside the
other protocol-owned reference Michelson scripts (`cpmm.tz`, `lqt.tz`).
Tests originate it from that path.
