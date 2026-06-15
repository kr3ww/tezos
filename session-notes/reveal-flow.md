# What happens at Reveal (SA-V1 PoC)

End-to-end trace of an `Old_reveal {public_key; proof = None}` manager
op against a fresh, allocated-but-not-yet-revealed implicit account on
this branch. The trace assumes a single-content operation; the same
logic applies per-content inside a batch.

## Op shape on the wire

```
Manager_operation {
  source     = pkh;                  (* the fresh implicit account *)
  fee        = ...;
  counter    = next_expected;
  gas_limit  = ...;
  storage_limit = ...;
  operation  = Reveal (Old_reveal { public_key; proof = None });
}
```

Signed with the legacy single-signature envelope (`Signature_alone`):
`signature = sign(secret_key, "\x03" ‖ canonical_bytes(unsigned_op))`.
Same wire shape as a pre-SA-V1 manager-op signature; no new manager-op
tag.

## Validate phase

`Authenticator_contract.check ctxt ~chain_id source op` runs. Steps:

1. `Internal_for_authenticator_contract.is_installed ctxt
   (Implicit_hash.of_pkh source)` → reads
   `Storage.Authenticator.Code.mem`. Returns `false` (the account is
   pre-reveal — no authenticator installed yet).
2. Falls through to `check_first_reveal ctxt source op`. This is the
   bootstrap path for accounts that don't have an authenticator yet.
3. `check_first_reveal` extracts the head `Reveal` content from the
   op, reads `public_key` from the reveal payload, and verifies the
   signature: `Operation.check_manager_op_signature public_key op
   signature` — i.e. the standard legacy single-signature check
   against the to-be-revealed pk.

Pre-charges: the per-algo gas cap is consumed at the start of the
manager-op flow (`Authenticator_contract.gas_cap_cost_for_op`).
Validate doesn't touch `Storage.Contract.Manager[pkh]` on this path.

If validation passes, the op moves to apply.

## Apply phase

`Authenticator.apply_reveal ~ctxt ~ctxt_before_op address reveal`
runs. For `Old_reveal {public_key; proof = None}`:

1. `Contract.must_be_allocated ctxt (Implicit pkh)` — re-checks
   allocation because fees may have emptied the source between
   validate and apply (failure here = `Empty_implicit_contract`).
2. `apply_bls_proof_for_manager_pk ctxt public_key proof` — verifies
   the BLS proof if any (none for an `Ed25519`/`Secp256k1`/`P-256`/`Mldsa44`
   reveal; a `proof = None` here just returns `ctxt` unchanged).
3. `Contract.check_reveal_consistency ~check_consistency:false ctxt
   pkh public_key` — runs the legacy
   [Previously_revealed_key] / [Inconsistent_hash] guards by reading
   `Storage.Contract.Manager.get ctxt (Implicit pkh)`:
   - Must return `Some (Hash _)`. `Some (Public_key _)` →
     `Previously_revealed_key`; `None` → installed-or-truly-absent
     dispatch (an authenticator already installed at this pkh would
     mean the account is already revealed too — same
     `Previously_revealed_key`).
   - The expected hash from the `Hash` slot is checked against the
     manager pkh; `~check_consistency:false` skips the further
     verification that `Signature.Public_key.hash public_key = pkh`
     since validate already proved that fact via the signature
     check.
   - {b Does not write [Storage.Contract.Manager].} The slot stays
     `Some (Hash pkh)`. The next step removes it.
4. `Old_reveal_result {consumed_gas = ...}` is built for the
   operation receipt.
5. Gas is set to `Unaccounted` (`Gas.set_unlimited ctxt`) — the
   install below is a protocol-mandated side effect of the reveal
   and runs without charging the user. The pre-install gas level is
   restored before returning.
6. `Internal_for_authenticator_contract.install_at_implicit
   ctxt_unlimited (Implicit_hash.of_pkh pkh)
   ~keys:[("default", public_key)]` runs:
   - `Storage.Authenticator.Code.init ctxt source (constant_ref)`
     writes the 50-byte
     `Prim (H_constant, [String "<KEY_RING_V1_HASH>"], [])`
     reference to the authenticator code slot. The constant itself
     was registered once at activation
     (`Init_storage.prepare_first_block`); the reference expands to
     `Authenticator_template.script` at every script-load via
     `Global_constants_storage.expand`.
   - `Storage.Authenticator.Storage.init ctxt source storage_lazy`
     writes the initial Michelson keyring
     `Pair "<pkh_b58>" { Pair "default" "<pk_b58>" }` (Readable
     form; admin-entrypoint mutations may later push this into
     Optimized binary form, which `Contract.get_storage` /
     `read_keyring_pk_from_authenticator` both still parse).
   - `Contract_manager_storage.remove_existing ctxt (Implicit pkh)`
     deletes the `Storage.Contract.Manager[pkh] = Hash _` slot.
     Atomic with the [Code, Storage] writes: same monadic step,
     same context.
7. Gas level restored to the saved value.
8. Returns `(ctxt, Old_reveal_result {consumed_gas}, [])` — the
   empty internal-operations list. No `Internal_origination_result`
   in the receipt.

## End state after one Reveal

| Storage | Value |
|---|---|
| `Storage.Contract.Manager[pkh]` | **absent** (deleted in step 6) |
| `Storage.Authenticator.Code[pkh]` | `Prim (H_constant, [String "<KEY_RING_V1_HASH>"], [])` (~50 B on disk) |
| `Storage.Authenticator.Storage[pkh]` | `Pair "<pkh_b58>" { Pair "default" "<pk_b58>" }` |
| `Storage.Contract.Counter[pkh]` | bumped (existing manager-op semantics, unchanged) |

The keyring is the single source of truth for the account's signing
keys. The legacy `Manager[pkh]` slot is gone for good.

## Subsequent ops from the now-revealed account

For any later manager op (transfer, delegation, admin entrypoint, ...):

- `Authenticator_contract.check` →
  `Internal_for_authenticator_contract.is_installed` reads
  `Storage.Authenticator.Code.mem` → `true` → `check_via_view` runs.
- `check_via_view` constructs the synthetic viewer
  (`make_viewer_script (Contract.Implicit source) view_input`) and
  runs it via `Script_interpreter.execute`. The `VIEW
  "authenticate_manager"` opcode resolves
  `Contract.Implicit source` through the broadened `Script_cache.find`
  → `Contract.get_script`, which dispatches Implicit destinations to
  `Storage.Authenticator`. The view's `CHECK_SIGNATURE` verifies the
  op_digest against the keyring's enrolled key.
- `step_constants.self` for the implicit-attached script execution
  is `Contract_hash.zero` (sentinel — the authenticator template is
  audited not to read `SELF` / `SELF_ADDRESS`).

For admin self-Transactions (`Transaction { destination = Implicit
source; entrypoint = "set_keys" | "add_key" | "remove_key" }`):

- `apply.ml`'s Transaction-to-Implicit dispatch arm falls through its
  per-name branches (`default` / `stake` / `unstake` /
  `finalize_unstake` / `set_delegate_parameters`) and lands on the
  catch-all that checks
  `Internal_for_authenticator_contract.is_installed`. If installed,
  routes to `apply_admin_entrypoint_at_implicit`, which loads the
  script via `Script_cache.find`, runs the entrypoint through
  `Script_interpreter.execute`, persists the updated storage back to
  `Storage.Authenticator.Storage` via
  `Internal_for_authenticator_contract.update_storage`, and refreshes
  the `Script_cache` entry.

The legacy manager-key surfaces (the
`/contracts/<pkh>/manager_key` RPC and the
`Contract_manager_storage.is_manager_key_revealed` /
`get_manager_key` / `reveal_manager_key` functions) all answer for
installed accounts by routing through the keyring's `default` entry
(or the first entry, if `default` has been removed by a `set_keys`
rotation). Pre-install accounts still consult the legacy
`Storage.Contract.Manager` slot first — the dispatch is "find the
Manager slot; only consult the authenticator namespace if the slot
is `None`," so the fresh-reveal gas budget is unchanged.

## Receipts

The Reveal op's receipt is just the `Old_reveal_result` carrying
`consumed_gas`. No `Internal_origination_result`, no
`Authenticator_install_result`. From the receipt-shape
perspective, a SA-V1 Reveal is indistinguishable from a pre-SA-V1
Reveal — the install is a silent storage side-effect.
