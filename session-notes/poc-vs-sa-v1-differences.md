# PoC vs SA-V1: differences

This branch implements an authenticator-contract PoC for stateful addresses. The
spec it's tracking is `session-notes/stateful-addresses-v1-draft.md` (with
accompanying `stateful-addresses-v1-remarks.md`). The PoC started before the
spec settled and has diverged from it; this file pins down the remaining delta.

Compiled from a baseline-list snapshot taken 2026-04-30 and reconciled against
the commits on `eugenz@tzx-poc-from-diane` as of 2026-05-20.

Five axes from the original baseline have since been closed by the
commit stack on this branch — see **§ Closed differences** below. The
remaining seven are catalogued in **§ Open differences**.

## Open differences

| # | Axis | PoC | SA-V1 |
|---|---|---|---|
| 1 | **Signing payload** | Legacy unsigned-op bytes under the generic-operation watermark `0x03`. `op_digest = Blake2b-256(0x03 ‖ canonical_bytes(op))` (see `authenticator_contract.ml:260`, `:271`). No domain separator, no `chain_id`, no `template_tag`, no separate address binding — counter rides inside `canonical_bytes(op)` only. | `op_digest = Blake2b("TZX_AUTH_V1" ‖ chain_id ‖ account_address ‖ template_tag ‖ counter ‖ canonical_bytes(op))` (§3.2). Domain separator isolates SA-V1 from the rest of the Tezos hash universe; `chain_id` is stronger cross-chain protection than `branch` (remarks §3); `template_tag` is forward-compat for a v2 template. |
| 2 | **Downgrade attack closure** | Per-op shape dispatch on the wire tag (0xff Signature_alone / 0xfe For_auth / 0xfd Passkey). No latch: an account that briefly went multi-key and then shrank back to one entry can again accept a legacy single-signature envelope. Counter binding closes the literal replay vector but the envelope contract is non-monotonic for downstream code. | Per-account one-way `version_latch` (§3.7). Once `|ring| ≥ 2` has ever held, the legacy envelope is rejected forever (`Encoding_version_downgrade`), even after a shrink. Spec frames the latch's primary value as monotonic envelope contract for wallets / signers / indexers (remarks §7) — replay closure is from the counter. |
| 3 | **Migration shape** | Mass migration at activation: `authenticator_migration.ml::init` iterates every implicit contract and installs the authenticator at the implicit address for each revealed bootstrap account. Works for the 5 testnet bootstraps; doesn't scale to ~5M mainnet implicits. | Lazy first-touch (§3.6): the authenticator is installed only when the account next signs a manager op. Activation block is small; users pay no upfront cost. Spec cites EIP-7702 (Pectra 2025) as concurrent precedent. |
| 7 | **`auth_gas_cap`** | Per-algorithm dispatch (`authenticator_contract.ml:71-73`): Ed25519 / Secp256k1 / P-256 / Mldsa44 cap at **12_000_000 milligas**, BLS and multi-key cap at **14_000_000 milligas**. Tuned via `sc_rollup-large-op` measurement (commit `b50f81d70c`, `d3ffcfd23a`). Note Mldsa44 lands inside the 12k envelope despite being PQ — the comment at `authenticator_contract.ml:28` calls this out. | Single `auth_gas_cap` (§3.8), preliminary benchmarks ~15k, **anchored on BLS** as worst-case (not Mldsa44 as initially assumed). Spec carries the OC2 open question on whether a per-block aggregate cap is also needed for spam-witness floods. Original 2026-04-30 baseline said "1_000_000 atomic gas, anchored on Mldsa44"; the spec has since revised both the magnitude (~15k preliminary) and the anchor (BLS) — leaving only the per-algo-vs-single-cap distinction between PoC and SA-V1 here. |
| 10 | **Ring growth bounds** | Enforced in the Michelson template (`contracts/authenticator.tz:329`): **max-keys = 10**. Per-key-name limit **31 bytes** enforced by `authenticator.ml:80` plus an on-chain regex allowlist (`13dc99fd99`). Tight implicit total of ~700 bytes. Forces short names. | Enforced in the protocol (§3.8): **max-keys = 16**, **max-key-name-length = 32 bytes**, derived per-account storage bound ~25 KiB worst case (16 × (32 B name + ~1312 B Mldsa44 pk + map overhead)). Larger budget overall; allows longer names within it. |
| 11 | **Passkey-verification primitive** (new since 2026-04-30) | **Option A** from §OC4: dedicated `CHECK_PASSKEY` Michelson primitive (commit `99c19444ad`). `ICheck_passkey` routes through `Script_signature.check_passkey → P256.verify_passkey → Hacl.P256.verify`, bypassing the unconditional Blake2b wrap that `Signature.P256.check` applies. Exposed in protocol environment V17. | Open consult OC4. Team round-2 lean is **Option C** (`lib_crypto/passkey.ml` function + thin Michelson wrapper) so the same verifier is callable from non-Michelson OCaml contexts (rollup kernels, signer harnesses, conformance test runners). Options A and B are still on the table. |
| 12 | **Passkey challenge-binding shape** (new since 2026-04-30) | In-Michelson, optimization-led. The opaque envelope (wire tag `0x03`) carries `PACK((name, authenticatorData, clientDataJSON, sig, challenge_offset))`. The passkey arm of `authenticator.tz` extracts a 43-byte slice at the wallet-supplied offset, asserts the surrounding `"challenge":"…"` literal, and compares to `base64url_nopad(op_digest)`. **Does not** check `type`, `origin`, `flags.UV`, `rpIdHash`, or `signCount` — gaps flagged in `session-notes/passkey-challenge-binding.md`. | §4.3 expects the verifier to validate `type == "webauthn.get"`, `challenge == base64url_nopad(op_digest)`, and `flags.UV == 1`. `rpIdHash` pinning is the explicit OC3 open consult — current default A leans on `op_digest`'s `chain_id` / `account_address` binding plus the browser-layer origin check, with per-entry rpId pinning as the alternative B. |

## Closed differences

These axes from the original baseline have been closed on this branch.
Listed with the commits that landed each.

### Items 6 + 8 — `Tzx_reveal` manager-op kind + counterfactual `tzx` addresses [closed]

**Pre-stack PoC posture.** The PoC carried both halves of a
counterfactual-address feature:

- a dedicated `Tzx_reveal` manager-op kind (tag 116, name
  `reveal_tzx`) whose payload was a `(keys, vanity)` pair;
- a `tzx` address class with `tzx = Blake2b(bytes_of_keys keys ‖
  vanity)`, materialised as a `Tzx_id` constructor on
  `Implicit_hash.t` and a dedicated `Tzx_hash` Blake2B module
  registered as protocol-environment hash kind in
  `TEZOS_PROTOCOL`.

The two halves were structurally interlocked: the `Tzx_reveal` op
only made sense against a `Tzx_id` source (the hash-consistency
check in `validate_reveal` enforced this), and a `Tzx_id` source
had no other entry path into the protocol because there is no
preceding `Manager[pkh] = Hash` slot to consult — only the reveal
payload itself committed the keys to the address.

**SA-V1 spec.** Both halves are out of v1 scope (§1 v1 scope, §2):

- "No new manager-operation tags; admin actions reuse existing
  `Transaction` infrastructure. Tags 116–119 stay available for
  future unrelated use."
- "Counterfactual `tzx = H(code, storage)` addresses — v2."

The spec frames the counterfactual address as future work
connected to cross-VM accounts under Tezos X / Canonical Rollup,
not a v1 feature. Without that future address class, the
`Tzx_reveal` op has no source to target and disappears with it —
which is why these two axes close together.

The v2 design that will eventually re-introduce a counterfactual
address class is sketched in
[stateful-addresses-v2-counterfactual-addresses.md](stateful-addresses-v2-counterfactual-addresses.md).
The v2 scheme differs from the PoC in its hash input
(`H(code, storage, salt)` rather than `H(keys, vanity)`) and in
introducing a CREATE2-style explicit salt; the PoC scaffolding
removed here is not directly reusable.

**Closed by.** (this commit) — drops `Tzx_reveal` and the entire
`tzx` address class in one pass, since neither half is independently
useful:

- `operation_repr.ml{,i}`: removes the `Tzx_reveal` variant from
  `type reveal`, the `Manager_operations.tzx_reveal_case` encoding
  (`tag = 48`, name `"reveal_tzx"`), the `make_manager_case 116`
  registration, and `PCase tzx_reveal_case` from
  `contents_cases_common`. Tag 116 returns to the pool of
  available manager-op tags.
- `apply_results.ml{,i}`: removes the `Tzx_reveal_result`
  constructor, its `Manager_result.tzx_reveal_case` encoding
  binding, its `Encoding.tzx_reveal_case` entry in `common_cases`,
  and the four `Reveal (Tzx_reveal _)` arms in `kind_equal`.
  Cascades through `apply.ml` and the lib_client / test-helper
  call sites that previously had to enumerate the variant.
- `authenticator.ml`: `validate_reveal` collapses to the single
  `(Old_reveal _, Public_key_hash _)` arm; the
  `Inconsistent_tzx_reveal` consistency check is gone.
  `seed_keys_of_reveal` and `apply_reveal` drop their
  `Tzx_reveal _` branches.
- `authenticator_contract.ml`: `check_first_reveal`'s bootstrap
  match drops the `(For_auth _, Tzx_reveal _)` arm (the only path
  that decoded a multi-key envelope against a `Tzx_reveal`
  payload's embedded keys); the remaining bootstrap arms cover
  the `Old_reveal` case only. The `For_auth` envelope is now only
  reachable via the view-based path after an authenticator has
  been installed.
- `authenticator_repr.ml`: drops `bytes_of_keys` and `hash_keys`
  (the tzx-address derivation helpers) and the doc reference to
  `Operation_repr.Tzx_reveal`. What remains is the wire encoding
  and pretty-printer for the `(name, pk)` seed list.
- `validate_errors.ml{,i}`: drops the three tzx-only error
  variants (`Old_reveal_with_tzx`, `Tzx_reveal_with_pkh`,
  `Inconsistent_tzx_reveal`) and their `register_error_kind`
  registrations.
- `implicit_hash.ml{,i}`: drops the `Tzx_id of Tzx_hash.t`
  constructor from `type t`. The type collapses to a single
  `Public_key_hash` variant — kept as a thin wrapper around
  `Signature.Public_key_hash.t` because the storage layer
  (`Storage.Authenticator.{Code,Storage}`, broadened by C2a/b)
  takes `Implicit_hash.Index` as its key functor and every
  caller already routes through `Implicit_hash.of_pkh`. The
  pkh-vs-tzx aliasing helper `pkh_may_equal_tzx_id`,
  `of_tzx_hash`, the `Tag 2` `tzx_id_case` data-encoding case,
  and the `assert false` branch of
  `pkh_of_implicit_hash_when_pkh_backed` all disappear with the
  variant.
- `tzx_hash.ml{,i}`: deleted. The `tzx(36)` b58check prefix
  registration goes with it.
- `TEZOS_PROTOCOL`: drops the `"Tzx_hash"` module entry, and
  `make -C manifest` regenerates the protocol library's `dune`
  to match.
- `contracts/authenticator.tz`: doc comments that referenced the
  "`Tzx_reveal` protocol path" are reworded to "reveal/install
  path" — the on-chain key-name validator is unchanged.
- `injection.ml`: the client's reveal builder drops its `Tzx_id _
  -> assert false` placeholder branch; the `Public_key_hash _`
  arm is now the only path and the explicit match collapses.

### Item 4 — Legacy `Manager[pkh]` entry on install [closed]

**Pre-stack PoC posture.** Kept. The PoC added the per-account KT1 mapping
alongside the existing `Manager` slot; both coexisted (no delete on
origination, no delete on `apply_reveal`). Indexers saw two sources of
truth.

**SA-V1 spec.** Deleted atomically with the install (invariant I-17 in
the original draft, §3.6 step 7 in the current draft). Single source of
truth post-install.

**Closed by.**
- `944dc7b581` — *Alpha: delete Manager[pkh] atomically on install (C4)*:
  `Authenticator_origination.install_at_implicit` now calls
  `Contract_manager_storage.remove_existing` after the
  `Storage.Authenticator` writes. `Contract_manager_storage` readers
  (`is_manager_key_revealed` / `get_manager_key` / `reveal_manager_key`)
  route through `Storage.Authenticator` for installed accounts, with a
  `Manager.find`-first dispatch that keeps the fresh-Reveal gas budget
  identical to pre-C4.
- `d10c61d28e` — *Alpha: skip the intermediate Manager[pkh] write at
  apply-reveal*: drops the wasted `Hash → Public_key` storage write that
  `reveal_manager_key` would do immediately before `remove_existing`
  deletes the slot. New `Contract_manager_storage.check_reveal_consistency`
  runs the validation half without the write; the apply path uses it
  instead of `reveal_manager_key`.

### Item 5 — Template storage [closed]

**Pre-stack PoC posture.** Inlined per origination:
`authenticator_template.ml` pastes ~4 KiB of binary as a hex literal and
the protocol paid storage burn for that ~4 KiB on every newly-originated
KT1.

**SA-V1 spec.** Closed template registered once as a global constant
under `KEY_RING_V1_HASH` at activation (§3.3); each account's `code`
field is the single 50-byte expression `(constant "<KEY_RING_V1_HASH>")`.
Reuses Hangzhou's global-constants table (remarks §5, §6).

**Closed by.**
- `b319dd6686` — *Alpha: register KeyRing v1 template as global constant
  at activation*: adds `Authenticator_template.key_ring_v1_hash`
  (Blake2b of the canonical encoding, computed at module load) and hooks
  `Global_constants_storage.register` into `Init_storage.prepare_first_block`.
- `7dbaea91e1` — *Alpha: install writes (constant <KEY_RING_V1_HASH>) as
  Code — item 5 (C3)*: `Authenticator_origination` writes
  `Prim (H_constant, [String hash_b58], [])` (~50 bytes) to the `Code`
  slot instead of the inline template. `Global_constants_storage.expand`
  inlines the full template at every script-load site (which runs before
  `parse_toplevel`), so the on-disk slot is small but the runtime is
  transparent.

### Item 9 — Where authenticator state lives [closed]

**Pre-stack PoC posture.** Each implicit account was paired with a
freshly-originated KT1; `Storage.Contract.Authenticator_contract :
pkh → KT1_hash` was a `pkh → KT1` indirection (`storage.ml:340`). The
KT1 held the keyring storage; `Authenticator_origination` recorded an
internal `Origination_result` in the operation trace.

**SA-V1 spec.** The keyring lives at the implicit account's own address,
in a new `Authenticator_contract[address]` storage namespace (no KT1
indirection, no separate originated contract). The lazy-install operation
result is just a counter bump + storage write, no internal-origination
trace.

**Closed by.**
- `8145c78176` — *Alpha: dual-write authenticator install (item 9 prep
  — C2a)*: adds `Storage.Authenticator` namespace keyed by
  `Implicit_hash.t`. Every install populates both the new namespace and
  the legacy KT1 (readers still consult the KT1 at this stage).
- `ff97cad81d` — *Alpha: broaden Contract.get_script / Script_cache to
  take Contract.t (C2b.1)*: behaviour-neutral API refactor of the
  protocol's script loader to accept any `Contract.t` (Implicit or
  Originated); Implicit destinations dispatch to `Storage.Authenticator`.
- `baf1fe0e71` — *Alpha: switch view + admin dispatch to
  Storage.Authenticator (C2b.2)*: flips the runtime. View dispatch
  pushes the source's own pkh as the VIEW target; apply.ml grows an
  admin-entrypoint fallback for non-reserved entrypoints on installed
  implicit destinations. Octez-client admin commands target the
  source's own pkh.
- `ebb057a089` — *Alpha: drop legacy KT1 origination and indirection
  artifacts (C2b-cleanup)*: removes the legacy half of
  `Authenticator_origination.originate` (renamed to
  `install_at_implicit`), drops `Storage.Contract.Authenticator_contract`
  namespace, drops the `authenticator : Contract_hash.t` field from
  the `Authenticator_contract.*` error variants.

The design rationale for picking the loader-broadening approach (Option C)
over the alternatives (extend `iview` directly, bypass the VIEW opcode)
is recorded in `session-notes/authenticator-dispatch-design.md`. The
end-to-end Reveal trace post-stack is in `session-notes/reveal-flow.md`.

## Cross-references

- PoC implementation: `src/proto_alpha/lib_protocol/authenticator*.{ml,mli}`,
  `src/proto_alpha/lib_protocol/contracts/authenticator.tz`,
  `src/proto_alpha/lib_protocol/authenticator_template.ml`,
  `src/proto_alpha/lib_protocol/contract_manager_storage.ml`,
  `src/proto_alpha/lib_protocol/storage.ml` (`Storage.Authenticator`).
- PoC migration: `src/proto_alpha/lib_protocol/authenticator_migration.ml`.
- PoC passkey wire format: `authenticator_contract.ml:339-451`.
- SA-V1 spec: `session-notes/stateful-addresses-v1-draft.md`.
- SA-V1 supporting discussion: `session-notes/stateful-addresses-v1-remarks.md`.
- Dispatch design choice: `session-notes/authenticator-dispatch-design.md`.
- Reveal flow trace: `session-notes/reveal-flow.md`.
- PoC passkey notes: `session-notes/passkey-verification-primitive-options.md`,
  `session-notes/passkey-challenge-binding.md`,
  `session-notes/passkey-client-integration.md`,
  `session-notes/passkey-helper-protocol.md`,
  `session-notes/passkey-e2e-sandbox-walkthrough.md`.
