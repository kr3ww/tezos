# Authenticator validator-contract — regression fixtures

Regression goldens listed in
`session-notes/authenticator-validator-contract-test-plan.md` §13.

| File | Pins | Landed with tier |
|---|---|---|
| `reg_validator_view_abi.tz.txt` | The Michelson type of the `%validate_manager` view (test-plan §4.1). | Tier B (Michelson ABI frozen) |
| `reg_protocol_error_ids.json` | The stable set of protocol error ids the validator-contract hook can emit (test-plan §3.4). | Tier C (error enum frozen) |
| `reg_migration_output.json` | Output of the migration run on a fixed fixture state (test-plan §5). | Tier E (migration implemented) |

The reference validator contract itself lives at
`src/proto_alpha/lib_protocol/contracts/validator.tz` alongside the
other protocol-owned reference Michelson scripts (`cpmm.tz`, `lqt.tz`).
Tests originate it from that path.

A CI check (to be wired when the corresponding tier lands) diffs the
regression goldens on every run; updating a golden requires an MR that
references this directory.
