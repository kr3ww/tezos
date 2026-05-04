# [DRAFT] Stateful Addresses v1

> Working draft · 2026-04-30 · open consults: 6 (OC1–OC6) · last locked decision: D12 (no runtime template-update in v1)

## Overview

Today on Tezos, an implicit account's manager authorization is bound to the public key revealed for that account. That key cannot be rotated or extended with additional manager keys while preserving the same address. As the ecosystem adds new schemes (passkeys, post-quantum Mldsa44, BLS aggregation) and new wallet patterns (social-login via OIDC-derived keys), this binding becomes the constraint that blocks v1 user experiences across the board.

We propose **Stateful Addresses (SA)**: each implicit account carries a small Michelson contract — the *authenticator* — that decides whether a manager operation is authorized. v1 ships exactly one closed authenticator template: a **KeyRing** holding `(name → public_key)` entries, with admin entrypoints to add and remove keys. The address is preserved. SA-v1 keeps identity binding off-chain: OIDC validation and WebAuthn user-presence ceremonies happen in wallets and identity providers. The protocol only verifies cryptographic signatures against keys already enrolled in the KeyRing.

| Use case | What it unlocks | Forcing function |
|---|---|---|
| **US-1** Social-login | OIDC-derived key as a first-class signer on the user's tz1 — no relayer in the trust path | v1 priority |
| **US-2** PQ migration | Add tz5 / Mldsa44 to an existing tz1; sign with either; retire tz1 | v1 |
| **US-3** Native passkey | WebAuthn / P-256 envelope with multi-device support; recovery via a second key | v1 |

This document presents the motivation and constraints (§1), the actors and what changes for them (§2), the protocol mechanism (§3), three end-to-end walkthroughs (§4), open decisions (§5), the security posture (§6), and the cross-team integration points (§7).

---

## §1 Motivation and constraints

### Current limitations

Today on Tezos:

- The manager pkh is set once (at Reveal) and is immutable. No rotation, no addition, no removal of keys.
- New signature schemes (PQ, BLS, passkeys) cannot be added to an existing account; they require a new account and a balance migration.
- OIDC-derived keys (social-login) can only be used through application-layer relayers — the user does not actually control a tz1 of their own.
- Passkeys are device-locked: lose the phone, lose the account, with no protocol-level recovery path.

### Design constraints

- **Address stability.** An account's tz* address must survive arbitrary key changes. No mass migration at activation; no user-visible re-keying.
- **No user pays for the upgrade.** SA-V1 activation aims to avoid per-account storage migration entirely; per-account state is established lazily on the first post-activation manager operation.
- **Backward compatibility.** Existing wallets, hardware signers, and indexers that only know the legacy single-signature envelope continue to work for single-key accounts indefinitely.
- **Bounded auth gas.** Authentication runs in a sandboxed environment with a hard gas cap; verifier cost is bounded regardless of the scheme (Mldsa44 worst-case anchors the cap).
- **Decentralization preserved.** No new manager-operation tags; admin actions reuse existing `Transaction` infrastructure. Tags 116–119 stay available for future unrelated use.

### Prior-art and design constraints

The patterns in §3 reflect constraints that have emerged across multiple production or near-production systems.
The bullets below trace how those patterns landed elsewhere and how SA-V1 relates to them:

- **ERC-4337 (Ethereum account abstraction)** pioneers a widely adopted account abstraction model via an alternative mempool and off-chain bundler-based validation
  → https://eips.ethereum.org/EIPS/eip-4337
  Subsequent work such as **ERC-7562 (validation rules)** formalizes validation-scope restrictions (e.g., slot association, opcode limitations) after operational experience highlighted divergence across implementations
  → https://eips.ethereum.org/EIPS/eip-7562
  **SA-V1 enforces these constraints directly at the protocol level**, avoiding reliance on off-chain enforcement.

- **Aptos AIP-104 (authenticator model)** proposes predicate-based authenticators returning `(bool, new_state)`, building on earlier account-model evolutions such as **AIP-39 (fee payer)** and related extensions including **AIP-113 (derivable accounts)**
  → AIP-104: https://github.com/aptos-foundation/AIPs/blob/main/aips/aip-104.md
  → AIP-39: https://github.com/aptos-foundation/AIPs/blob/main/aips/aip-39.md
  → AIP-113: https://github.com/aptos-foundation/AIPs/blob/main/aips/aip-113.md
  This line of work reflects a broader shift toward programmable authorization with explicit state transitions.
  **SA-V1 adopts a restricted form (read-only view)**, relying on the protocol-managed counter for replay safety.

- **Starknet** separates validation and execution (`__validate__` / `__execute__`), later described in SNIP-6
  → https://github.com/starknet-io/SNIPs/blob/main/SNIPS/snip-6.md
  **SA-V1 adopts this separation conceptually**, enforcing deterministic validation and standard execution paths.

- **EIP-7702 (Ethereum account delegation)** explores per-transaction delegation of account behavior
  → https://eips.ethereum.org/EIPS/eip-7702
  While the mechanism differs, both approaches illustrate **incremental evolution of account behavior without requiring immediate global migration**, a pattern observed across ecosystems.

- **WebAuthn (W3C standard)** defines passkey-based authentication
  → https://www.w3.org/TR/webauthn-2/
  Support for P-256 / WebAuthn verification has been explored in blockchain systems (e.g., **RIP-7212 (P256 precompile proposal)**)
  → https://github.com/ethereum/RIPs/blob/master/RIPS/rip-7212.md
  **SA-V1 integrates passkey support at the protocol boundary**, while keeping identity-provider semantics at the wallet layer.

- The **"cancel-by-any-key"** affordance has no widely established precedent in existing account-abstraction systems and is **intentionally excluded from v1**, as the closed-template model and protocol-governed evolution remove the need for such a mechanism.

SA-V1 adopts patterns that have converged across these systems (predicate model, native sandbox enforcement, slot-association isolation, lazy migration, scheme-byte boundary, BLS PoP at registration) and avoids approaches that have proven harder to standardize or enforce in practice (e.g., off-chain bundler conventions, per-transaction re-delegation, or universal dual-sign rotation requirements). The detailed adoption ledger in Appendix B traces every adopt / adapt / reject decision back to its source.

### v1 scope

**In v1:**

- Closed KeyRing template only (single template; canonical source fixed at activation via the global-constants table).
- `%authorize` is a read-only Michelson view returning `bool`.
- Existing per-account manager-op counter reused for replay safety; no KeyRing-internal counter.
- `%add_key` / `%remove_key` via standard `Transaction` self-calls (no new manager-operation tags).
- Lazy migration on first post-activation manager op; legacy `Manager[pkh]` slot deleted atomically.
- Three end-to-end flows demonstrated: social-login (US-1), tz5 / Mldsa44 (US-2), native passkey (US-3).

**Not in v1** (each with deferral target):

- Arbitrary Michelson authenticators — v3, requires a synthetic-op or generic-observation-registry mechanism that doesn't yet exist.
- State-mutating `%authorize` — v2 may revisit alongside per-key state (forward-compat note in §3.1).
- `%update_authenticator` / `%cancel_update_authenticator` — D12; future template changes happen via protocol amendment, not per-account on-chain operations.
- Per-key replay counters — Q6, deferred to v2 alongside weighted multisig.
- Weighted multisig (per-key weights + N-of-M threshold; Flow-style) — v2.
- Sponsored operations (sender ≠ sponsor) — D3, deferred to v1.1.
- Counterfactual `tzx = H(code, storage)` addresses — v2 work. Relevant to future cross-VM account continuity under Tezos X / Canonical Rollup, but not required for SA-v1. Fuller framing in §7.

---

## §2 Actors and what changes for them

### Account holder

- Tz* address unchanged forever.
- After first post-SA manager op: account carries a KeyRing instead of a single manager pkh.
- Can `%add_key` / `%remove_key` via self-Transactions; multi-device, recovery-key, and PQ scenarios all use the same admin path.
- Per-account manager-op counter unchanged from today (used as anti-replay binding inside `op_digest`).

### Wallet

- Computes `op_digest` locally (32-byte Blake2b) and signs it with the user's selected key. Replaces today's signing payload (canonical op bytes under the `Signature.t` watermark).
- Emits one of two envelopes: legacy (single-signature, bytes-identical to today's `Signature.t`) for single-key accounts, or named (`(key_name, signature_bytes)`) for multi-key accounts.
- Reads `/manager_keys` (new plural endpoint) to discover the account's ring; `/manager_key` continues to work for ring-of-1.
- Onboarding: must enrol at least one recovery key (mandatory wallet-side default for beta posture in v1).

### Indexer / explorer

- Switch from `/manager_key` (single pk) to `/manager_keys` (named map) once `template_tag` exists for an account.
- "Is account revealed?" predicate substituted to `template_tag exists` post-SA.

### L2 / TezLink / Etherlink
- **TezLink (Michelson rollup) — direct reuse.** TezLink runs Michelson at the smart-rollup VM, so the §3 mechanism (auth-as-view, KeyRing template, op_digest, admin entrypoints) is reusable as-is. The L1 spec serves as a reference design.
- **Etherlink (EVM rollup) — aliasing at v1 launch.** Etherlink runs an EVM, not Michelson. SA mechanism doesn't reach Etherlink directly in v1; cross-L2 account continuity at launch is handled at the wallet/UX layer via aliasing (separate L1 / TezLink / Etherlink accounts mapped under one user label).
- **Future direction: cross-VM accounts under Tezos X / Canonical Rollup.** If SA-V1 lands gas-efficient enough, Etherlink can adopt Michelson **for the account-management layer only** (the auth gate), enabling a single logical "tzx" account holding scheme-specific keys per VM. Post-v1 (§1 v1 scope, tzx item). v1's job is to land the substrate efficiently — keeping the door open is a core value, not a side-effect.
- **Code-sharing point in v1: passkey verification** (subject to OC6 closure; details in §7).

---

## §3 Mechanism

### 3.1 Authenticator interface

Each implicit account carries a Michelson contract exposing two surfaces:

- **`%authorize` view** (auth-mode, sandboxed, read-only). Signature `(op_digest, witness) → bool`. Invoked by the protocol at the validity-phase auth gate using the existing view-execution path (the same one `/run_view` uses). Reads the KeyRing storage; never writes.
- **Admin entrypoints** (call-mode, standard Michelson). `%add_key`, `%remove_key`. Invoked via standard `Transaction` self-calls (`source = destination = account`). Execute in the apply phase under standard Michelson semantics.

`%authorize` and admin entrypoints occupy disjoint Michelson namespaces (view vs entrypoint), so call-mode invocation of `%authorize` is impossible by construction — no runtime guard needed.

> **Decision (locked, D11).**[^d-ledger] `%authorize` is a Michelson view returning `bool`, not an entrypoint returning `(bool, new_storage)`.

[^d-ledger]: The full D-ledger (D1–D12 and any later additions) lives in [companion-spec.md](companion-spec.md). This HLD references only the locked decisions whose rationale is load-bearing for the §3 mechanism (D6 envelope latch, D7 lazy install, D8 global-constants source, D11 view shape, D12 no runtime template-update). Non-contiguity is therefore expected: D1–D4, D9, D10 are unreferenced here because they are operational or scoped narrower than this exec summary; **D5 was removed by Pass C (2026-04-29)** — it carried the `update_auth_delay_blocks` constant alongside `%update_authenticator`, both gone in v1, superseded by D12. The companion-spec preserves the D5 slot with an explanatory line rather than renumbering. *Why:* replay safety lives in the existing per-account counter (§3.4), so no auth-phase write is needed. *Alternative considered:* state-mutating entrypoint shape — rejected because it forces a synthetic-op protocol mechanism (substantial new surface) for a state mutation we don't need. v2 features that introduce per-key state may need to migrate back to a state-mutating shape — explicit forward-compat note recorded here.

### 3.2 op_digest

The 32-byte commitment the protocol computes per manager op (or per batch). **`op_digest` is the new payload that wallets sign for stateful-addressed accounts.** Michelson never computes the digest; the protocol does, and the wallet recomputes locally to sign.

```
op_digest = Blake2b(
    "TZX_AUTH_V1"               (* domain separator *)
  ‖ chain_id                    (* cross-chain replay guard *)
  ‖ account_address             (* cross-account replay guard *)
  ‖ template_tag                (* binds active template; forward-compat for v2+ *)
  ‖ counter                     (* existing per-account manager-op counter *)
  ‖ canonical_bytes(op_or_batch)
)
```

Scope: per batch. A batch of N manager ops shares one `op_digest`; each op carries an independently-encoded witness.

> **Decision (locked).** Protocol-computed digest, not Michelson-computed. *Why:* Michelson computing the digest itself would reproduce protocol logic in template code with risk of divergence. *Alternative considered:* drop chain_id binding — rejected, cross-chain replay is a real concern (cf. EIP-7702 cross-chain `delegated_authorization` discussions).

### 3.3 KeyRing template (v1's only template)

```
type key_entry = { pk : public_key }   (* v2 reserves: weight, threshold_share *)

type key_ring_storage = {
  ring          : map<string, key_entry>;  (* name → entry, |ring| ≤ 16 *)
  version_latch : bool;                    (* one-way: false → true *)
}
```

Auth body (view): `(op_digest, witness) → bool` where `witness = (key_name, signature_bytes)`. Look up `key_name` in `ring`; verify the signature against `op_digest` using the scheme indicated by the entry's public key; return the verification outcome.

The canonical KeyRing source is registered once at SA-V1 activation in the existing global-constants table (Hangzhou Dec 2021 mechanism). Each stateful-addressed implicit stores `code = (constant "<KEY_RING_V1_HASH>")` (~50 bytes / account, vs ~4 KiB inline). No user pays for this registration.

> **Decision (locked, D8).** Canonical KeyRing source via global-constants table. *Why:* reuses a production-tested Tezos mechanism (4 years on mainnet) with no net-new storage layer. *Alternatives considered:* context-layer indirection / protocol-binary synthesis / template-registry contract — all viable but bespoke; global constants is the lowest-implementation-risk path.

### 3.4 Counter and anti-replay

Anti-replay is **cryptographic**, via the existing per-account manager-op counter binding into `op_digest`:

- The counter is part of `op_digest` (§3.2).
- The manager counter remains protocol-managed as today; SA-V1 preserves the existing bump semantics, which [companion-spec.md](https://hackmd.io/BQl0s7flTFOvW9S-xl0VDw) §2 pins precisely. *Bump rule, summarized:* the per-account counter increments by exactly 1 per included manager op (whether apply succeeds or fails — the bump fires whenever a fee is debited), starting from a per-account `next_expected` that the wallet reads via `/contracts/<addr>/counter` and matches in the signed payload.
- Each signed witness commits to a specific counter value → single-use.

The KeyRing template carries no counter field of its own. SA-V1 introduces no new replay-safety machinery: stateful and non-stateful accounts share the same counter mechanism. This is also what lets `%authorize` be a view rather than a state-mutating entrypoint (§3.1) — there is no KeyRing-internal state to bump on each op.

> **Decision (locked, round-2 review).** Reuse the existing per-account counter; no KeyRing-internal counter in v1. *Why:* the per-account counter already serves replay safety today; introducing a second one would duplicate machinery. *Alternative considered:* per-key counters in v1 — rejected as v2 forward-path (Q6); per-key state introduces per-op writes that conflict with the view shape.

### 3.5 Validation pipeline

For each manager op whose source is a stateful account:

1. Parse op header (incl. version byte; reject `Encoding_version_downgrade` if `version_latch ∧ legacy_envelope`).
2. Resolve authenticator (lazy install if missing — see §3.6).
3. Compute `op_digest` (§3.2). Counter handling follows the existing per-account manager-op rules — see §3.4.
4. Decode witness; resolve key by `name`.
5. Invoke the `%authorize` view under the §3.8 sandbox with `(op_digest, witness)`. Returns `bool`; never writes.
6. On `true` — transfer fee, run apply phase. (Fee transfer is the entry to the apply phase, as in current Tezos manager-op semantics; SA-V1 does not move the fee debit earlier into the validity phase. Steps 1–5 above all execute before any balance change.) Apply-phase failure rolls back op effects but keeps the fee. No auth-storage commit step (the view is pure).
7. On `false` — Permanent-invalid (`Auth_returned_false`), no fee.

**Consensus-layer carve-out.** Non-manager operations (consensus attestations, pre-attestations, denunciations, slashing application) do not engage the auth gate — they continue under existing semantics. Bakers' consensus keys are independently managed via `Update_consensus_key` and are orthogonal to KeyRing membership; bakers' own *manager* ops (including `Update_consensus_key` itself) do route through `%authorize` like any other source.

### 3.6 Lazy migration

Existing tz1/tz2/tz3/tz4/tz5 accounts acquire the authenticator on first post-upgrade manager op. Resolution order:

1. `Contract.Authenticator[address]` exists → use it.
2. Else `Contract.Manager[pkh] = Public_key pk` → install `KeyRing({"default": pk})` lazily; use it. The legacy `Manager[pkh]` slot is **explicitly deleted** atomically with the install.
3. Else → unrevealed.

The legacy three-way split of the `Manager` slot is `None` / `Hash _` (allocated but never revealed — pkh known, pk not yet committed) / `Public_key _` (revealed). Branch (2) above matches only the `Public_key` case; both `None` and `Hash _` fall to branch (3) and are treated as unrevealed — they continue under the existing pre-SA Reveal-then-act flow, which post-SA installs the KeyRing directly (no legacy `Manager` write).

No mass migration at activation.

> **Decision (locked, D7).** Lazy install on first-touch + atomic legacy-slot delete. *Why:* avoids activation-block mass writes (operationally risky for millions of accounts), opt-in by feature use rather than by explicit op. *Alternative considered:* explicit `Migrate_to_authenticator` op — rejected for leaving a long un-migrated tail. EIP-7702 (Ethereum Pectra 2025) is concurrent precedent for the lazy-install shape, reached independently.

### 3.7 Signature encoding

Two envelope variants, both produced via the standard `data_encoding` machinery:

- **Legacy single-signature envelope** — bytes-identical to today's `Signature.t`. Used by single-key accounts (KeyRing of size 1).
- **Named envelope** `(key_name, signature_bytes)` — used by multi-key accounts.

A per-account `version_latch` (one-way bool, false → true) flips on the first successful admin entrypoint that produces `|ring| ≥ 2`. Once true, the legacy envelope is rejected for that account (`Encoding_version_downgrade`), even if the ring later shrinks back. A three-protocol-upgrade dual-accept window precedes any deprecation hardening.

Non-manager ops (consensus, denunciations) always use the legacy envelope.

> **Decision (locked, D6).** Per-account one-way `version_latch`. *Why:* once an account is multi-key, the legacy envelope is ambiguous (no key identifier); a *latch* (vs a dynamic `if |ring| ≥ 2` check) closes a replay window where an attacker could add a key, sign legacy, then remove the key. *Alternative considered:* require named envelope on day 1 — rejected for ecosystem cost (every wallet, signer, indexer would break on activation).

### 3.8 Auth-mode sandbox and hard caps

`%authorize` runs as a Michelson view. Some restrictions are structural (views cannot emit `TRANSFER_TOKENS` / `CREATE_CONTRACT` / `EMIT`). The protocol pins additional rules to keep auth deterministic across mempool simulation and block inclusion:

Forbidden in `%authorize`: `LEVEL`, `NOW`, `MIN_BLOCK_TIME` (non-determinism); `BALANCE`, `SELF`, `SELF_ADDRESS`, `CHAIN_ID` (context not in the digest's binding); `STORAGE_BURN`; cross-contract `VIEW` calls.

Hard caps:

| Cap | Value | Rationale |
|---|---|---|
| `auth_gas_cap` | 1_000_000 | 2× ERC-4337's `verificationGasLimit` (500 k for Secp256k1); 2× covers Mldsa44 worst-case headroom. Final-locks at the Mldsa44 benchmark (Q1). |
| `max_keyring_storage_size` | 32_768 bytes | Bounds per-account ring growth from `%add_key` spam (DoS class). 2 orders of magnitude above plausible legitimate use. |
| `max_keys_per_ring` | 16 | Multi-device + recovery-key user (~12 keys) with headroom; keeps admin-mode iteration cheap. |

The canonical KeyRing source itself is fixed at activation; its size is bounded once at registration time, not per-account.

> **Decision (locked).** Blacklist sandbox profile + per-invocation runtime gas check. *Why:* simple to implement, smaller v1 spec change. *Alternative considered:* whitelist (invert to allow-list) — open consult OC3 for the Michelson team; smaller surface, larger spec change.

---

## §4 Walkthroughs

Each walkthrough exercises one use case end-to-end against the §3 mechanism. Happy path + selected error cases + acceptance criteria.

### 4.1 US-1 — Social-login

**Scenario.** User signs in with Google. The wallet derives a private key bound to that identity (via MPC or OIDC+ZK; Web3Auth is the most widely deployed integration today). The derived key lands as a regular entry in the account's KeyRing — same shape as any other key. The user signs their first manager op directly with the OIDC-derived key, with no application-layer relayer in the trust path.

**Sequence (happy path).**

1. User taps "Sign in with Google" in the wallet. Wallet runs the OIDC flow; obtains the derived `pk`.
2. Wallet sends a Reveal op for `pk` against the user's not-yet-revealed tz1 address.
3. Protocol applies Reveal under §3.6 lazy install: writes `Authenticator[address] = KeyRing({"default": pk})`, no legacy `Manager` write.
4. Wallet prompts for a **recovery key** (hardware wallet / second device passkey). User enrols it via `%add_key("recovery", recovery_pk)`. Self-Transaction signed by `default`. `version_latch` flips to `true` (|ring| = 2). Subsequent legacy envelopes for this account are rejected.
5. User can now sign manager ops from either key.

**Selected error cases.**

- *E1.5 — User loses access to OIDC account post-onboarding.* If the user has the recovery key (mandatory wallet-side prompt), they sign `%remove_key("default")` from the recovery key and re-enrol the OIDC-derived key. Without a recovery key, they're locked out — which is why the wallet must refuse single-key OIDC onboarding (AT1.4 below).
- *E1.7 — OIDC-derived `pk` collides with another user's `pk`.* Cryptographically infeasible at honest parameters; if it occurs, first-Reveal-wins. Acknowledged residual risk.
- *E1.11 — Wallet emits legacy envelope after `version_latch` flipped.* Op rejected with `Encoding_version_downgrade`. Wallet re-encodes with named envelope.

**Race condition.**

- *R1.1 — Reveal vs leaked OIDC share.* User's first funded op (Reveal) is in the mempool; concurrently an attacker compromises the OIDC share and submits a competing Reveal. Mitigation: first-Reveal-wins (mechanically, the second Reveal hits an already-installed authenticator and is rejected). If user lands first, attacker locked out. If attacker lands first, user recovers per E1.5 (recovery-key path), assuming AT1.4 was honoured.

**Acceptance.**

- *AT1.1 (domain).* User can sign their first manager op directly with the OIDC-derived key, without an application-layer relayer in the trust path.
- *AT1.4 (domain, beta-posture gate).* Wallet refuses to complete onboarding without enrolling at least one recovery key in addition to the OIDC-derived key.
- *AT1.M1 (mechanism).* After first Reveal of an OIDC-derived `pk`: `template_tag = KEY_RING_V1`, ring = `{"default" → web3auth_pk}`, `version_latch = false`, `Manager[pkh]` slot absent.

### 4.2 US-2 — PQ migration (tz5 / Mldsa44)

**Scenario.** A tz1 user wants to add a tz5 (Mldsa44, post-quantum) key alongside their existing tz1, sign with either, and eventually retire the tz1 once they're confident. No new account, no balance migration, no address change.

**Sequence (happy path).**

1. User enrols tz5 key: signs `%add_key("pq", tz5_pk)` from `default` (tz1). Self-Transaction. `version_latch` flips to `true` (|ring| = 2).
2. User signs the next manager op from either tz1 or tz5 (single-key-authorizes; v2 may add weighted-multisig policies).
3. Once confident in tz5: signs `%remove_key("default")` from `pq` (tz5). Now tz5 is the only signing path.

**Selected error cases.**

- *E2.4 — Mldsa44 verification exceeds `auth_gas_cap`.* Op is Permanent-invalid (`Auth_gas_exceeded`), no fee. Final-locks the cap value; closes Q1 negatively if it triggers — the cap must be raised or the verifier optimized.
- *E2.6 — Apply-phase fails after `%authorize` returns true.* Standard Tezos manager-op semantics apply (fee charged, op effects rolled back, counter advance per existing rules). Wallet re-signs the corrected op against the post-failure account state and resubmits. No two-counter reconciliation (SA-V1 introduces no KeyRing-internal counter).
- *E2.8 — Last-key removal attempt.* `%remove_key` of the only ring entry rejected with `Empty_ring_after_removal`.

**Race condition.**

- *R2.1 — Concurrent `%add_key` and `%remove_key` from different mempool views.* Counter binding ensures serializability: the `%remove_key` is signed with a digest containing the post-`%add_key` per-account counter; if it arrives first, signature verification against the wrong counter fails and the op is Permanent-invalid. The user's wallet re-signs against the actual-state counter and resubmits.

**Acceptance.**

- *AT2.1 (domain).* User can add a tz5 key to their tz1 account and sign the next manager op from either key, without delay.
- *AT2.2 (domain).* User can retire the tz1 key by signing `%remove_key("default")` from the tz5 key.
- *AT2.M1 (mechanism).* After `%add_key("pq", tz5_pk)`: ring contains both entries; `version_latch = true`; legacy envelopes for this account are rejected.

### 4.3 US-3 — Native passkey

**Scenario.** User enrols a passkey (biometric WebAuthn ceremony on phone) and signs the next manager op with face/touch verification — no separate password or key file. Multiple passkeys per account (one per device); add and remove without protocol upgrade. Recovery via a second key (typically a hardware wallet).

**Sequence (happy path).**

1. User enrols passkey: WebAuthn ceremony produces an ECDSA-P-256 public key. Wallet signs `%add_key("phone", passkey_pk)` from `default`.
2. User signs the next op: WebAuthn assertion ceremony produces `(authenticatorData, clientDataJSON, sig)`. Wallet wraps this as the witness; sends the op.
3. Protocol invokes `%authorize`; the view delegates to a passkey-verification primitive (illustrated below as `CHECK_PASSKEY` per Option A — the actual call site depends on OC6 closure: under Option A it is the dedicated Michelson primitive shown here; under Option C it is a thin Michelson wrapper over `lib_crypto/passkey.ml`; under Option B it is reconstructed in Michelson over `CHECK_P256_RAW`). The verification — independent of OC6 outcome — checks `type == "webauthn.get"`, `challenge == base64url_nopad(op_digest)`, `flags.UV == 1`, and the ECDSA-P-256 signature over `authenticatorData ‖ SHA256(clientDataJSON)`. Returns `true`.

**Selected error cases.**

- *E3.1 — `clientDataJSON.challenge` carries the wrong base64 variant (padded vs no-pad).* `CHECK_PASSKEY` rejects; auth returns false. Common wallet bug; reference impl + conformance suite catch it.
- *E3.4 — `flags.UV = 0` (non-biometric / no user-verification).* `CHECK_PASSKEY` rejects. UV is mandatory at the protocol level.
- *E3.7 — Passkey-only account, phone lost.* Locked out. Wallet must refuse this onboarding shape (AT3.4 below).

**Race conditions.** No US-3-specific races beyond the cross-cutting counter / mempool serialization captured in R2.1. Cross-device passkey sync (iCloud Keychain, Google Password Manager) is acceptance behavior, not a race — covered by AT3.3 in [companion-wallet.md](https://hackmd.io/qk3mboSZT-ykKLo0_4f6ZQ) §4.4.

**Acceptance.**

- *AT3.1 (domain).* User can enrol a passkey and sign the next manager op from the phone with face/touch verification.
- *AT3.2 (domain).* User can lose their phone and recover via the hardware-wallet ring entry, signing `%remove_key("phone")`.
- *AT3.4 (domain).* Wallet refuses passkey-only onboarding (must enrol a recovery key alongside).
- *AT3.M3 (mechanism).* `flags.UV = 0` envelope is rejected by the passkey-verification primitive (call site per OC6).

---

## §5 Open decisions

### Q1–Q10 — design questions

| Q | Topic | Status | Resolution |
|---|---|---|---|
| Q1 | `auth_gas_cap` | Resolved-tentative | 1_000_000; final-locks at the Mldsa44 benchmark. |
| Q2 | Sandbox profile | Open / blocking | Closes via OC3. |
| Q3 | pkh-abstraction landing | Strategy decided, execution pending | Stub-first staged. |
| Q4 | `update_auth_delay_blocks` | Removed from v1 | No runtime template-update mechanism in v1. |
| Q5 | `auth_state` on apply-failure | Resolved by view shape | No auth-state to persist. |
| Q6 | Counter shape | Mostly decided | Per-account v1; per-key v2. |
| Q7 | Consensus / companion-key dangling | Closed — not a protocol concern | Independent pkh; wallet UX warns. |
| Q8 | Delay on `%add_key` / `%remove_key` | Locked v1 | No delay; lockout class deferred to v2 weighted multisig (or OC1). |
| Q9 | Duplicate `pk` in ring | Locked v1 | Permissive; only duplicate `name` is rejected. |
| Q10 | `clientDataJSON.origin` pinning | Locked v1 | Dropped; chain-binding via `challenge == op_digest`. |

### OC1–OC6 — open consults

Pros/cons inlined; no recommendation made.

- **OC1 — Lockout-class mitigation.** A: accept (current Q8 closure; industry default). B: forbid `%remove_key` of any non-self key while `|ring| > 1` (closes the hole; UX cost; auth-mode → call-mode witness threading hazard). Security-team consult.
- **OC2 — Gas-cap composition.** `auth_gas_cap` (1M) + `hard_gas_limit_per_operation` (1.04M) ⇒ 40 k for apply phase. A: lower auth_gas_cap to 600 k. B: bump hard_gas_limit. C: accept the 40 k apply budget. Plus a sub-question on per-block aggregate auth-gas cap to defend against spam-witness floods. Protocol/baker team consult.
- **OC3 — Sandbox blacklist vs whitelist.** A: extend blacklist (current §3.8). B: invert to whitelist (smaller surface, larger spec change). Closes Q2. Michelson-team consult.
- **OC4 — Cross-app credential confusion (Q10 follow-up).** A: accept current Q10 closure. B: re-introduce per-entry rpId pinning at the protocol level. Lean A; security-team consult.
- **OC5 — Canonical-bytes sourcing for `KEY_RING_V1_HASH`.** A: lock canonical Micheline bytes in `default_parameters.ml`. B: re-derive from `.tz` source at activation. Protocol-team consult.
- **OC6 — Passkey-verification primitive scope.** Three options on the table; team round-2 lean is Option C, conditional on whether Etherlink's kernel needs direct `lib_crypto` access at v1 launch (see §7 coordination ask 2).
  - *A:* Dedicated `CHECK_PASSKEY` Michelson primitive (current baseline). Optimized native verification, small KeyRing footprint. Bakes WebAuthn shape into the protocol. Reaches TezLink (Michelson rollup) for free; for v1-launch Etherlink (EVM), bridged at the rollup-kernel level if needed.
  - *B:* Generic `CHECK_P256_RAW` Michelson primitive + Michelson WebAuthn reconstruction. More agnostic on WebAuthn shape; heavier KeyRing source; Michelson-side parser audit risk; same Michelson-vs-non-Michelson reach as A.
  - *C:* `lib_crypto/passkey.ml` function + thin Michelson wrapper. **Non-Michelson-context portability** — Etherlink (EVM at v1 launch) and any future non-Michelson rollup, plus non-protocol OCaml tooling (signer harnesses, conformance test runners), can call the lib_crypto function directly. For Michelson-running L2s (TezLink, future Etherlink under the Tezos X path), Option A reaches them automatically — so Option C's lever is narrower than "L2 portability" in general; it specifically benefits v1-launch Etherlink and non-protocol OCaml contexts. Same OCaml-layer optimization as A; localized WebAuthn-shape commitment in shared lib_crypto.

  Closes via Michelson + security + Etherlink team consult.

---

## §6 Security posture

**Threat-model summary.** The auth gate runs in a deterministic, gas-capped Michelson sandbox. Replay safety is cryptographic, via the existing per-account counter binding into `op_digest`. Admin entrypoints follow standard self-Transaction semantics (no auth-phase write surface). Lazy install is atomic with legacy-slot delete (no half-state window). The single sustained DoS vector is the spam-witness auth-gas attack (F17, see OC2).

**Key invariants.** Shown here: the headline invariants load-bearing for this exec summary (replay safety, downgrade-attack closure, lockout prevention, atomic migration, template-substitution foreclosure, view-shape write discipline). The full F1–F17 / I-1–I-19 / INV-L1–L5 set with per-item rationale lives in [companion-spec.md](https://hackmd.io/BQl0s7flTFOvW9S-xl0VDw); the items not surfaced here cover finer-grained protocol-internal invariants (e.g., gas accounting, sandbox enforcement, encoding round-trips) that don't change the strategic security posture.

- **I-8** — Replay safety: per-account manager-op counter monotone, bound in `op_digest`. SA-V1 introduces no KeyRing-internal counter.
- **I-9** — `version_latch` one-way: closes the legacy-envelope downgrade-attack class once an account has ever been multi-key.
- **I-12** — `|ring| ≥ 1` post any committed update: prevents empty-ring lockout.
- **I-17** — Lazy install deletes legacy `Manager[pkh]` slot atomically.
- **I-18** — `KEY_RING_V1_HASH` is a fixed protocol constant: forecloses template-substitution at the storage layer.
- **I-19** — KeyRing storage writes occur only via lazy install or admin entrypoints under self-Transaction; `%authorize` is a view and performs no writes.

Full F1–F17 / I-1–I-19 / INV-L1–L5 lists with per-item rationale → [companion-spec.md](companion-spec.md) §3 (threats), §4 (invariants), §5 (lazy-migration invariants).

---

## §7 External coordination

This section flags concrete cross-team integration points; structured for direct hand-off (modelled on AQEAB's "From BLS to BLS" subsection).

### For wallet teams

- **Conformance suite** ships with v1: counter handling (read `/contracts/<addr>/counter` as today, single counter), passkey enrolment (recovery-key prompt mandatory), multi-key UX (active-key surfacing, default-key selection), migration UX (first-op storage cost surfaced from current protocol constants — order of low-hundredths of a tez), envelope versioning (legacy → named on `version_latch` flip).
- **Beta-posture gate.** Wallets that don't enforce a multi-key onboarding default for US-1 / US-3 ship in UX-fragile state — explicit in the conformance suite. Production posture is gated on this default + v1.1 in-protocol fee sponsorship.

### For L2 / TezLink / Etherlink teams

- **TezLink — direct mechanism reuse.** §3 reuses as-is at the smart-rollup VM level (same Michelson interpreter, same KeyRing template, same op_digest, same admin entrypoints). What's L1-specific and not directly portable: the lazy-install path for existing tz1/tz2/tz3/tz4/tz5 accounts (TezLink has its own address-establishment semantics) and the global-constants registration of `KEY_RING_V1_HASH` (a v1 storage-deduplication choice for L1, not a mechanism property).

- **Etherlink — aliasing at v1 launch.** Etherlink runs EVM at the rollup VM; the SA Michelson mechanism doesn't reach it in v1. Cross-L2 account continuity is handled at the wallet/UX layer via aliasing (separate L1 / TezLink / Etherlink accounts mapped under one user label) until the future Tezos X path lands.

- **Future direction — cross-VM accounts under Tezos X / Canonical Rollup.** Per discussion: if SA-V1 lands gas-efficient enough, Etherlink can adopt Michelson *for the account-management layer only* (the auth gate). End-state: one logical "tzx" account holding scheme-specific keys per VM (one for TezLink, one for Etherlink, etc.). v1 is the substrate; tzx itself is v2 (§1 v1 scope).

- **Code-sharing point in v1: passkey verification** (subject to OC6 closure). Under Option C — current team-leaning direction — `lib_crypto/passkey.ml` is callable from any OCaml context including rollup kernels written in OCaml. Salvage source: the existing passkey exploratory branch (`lib_crypto/bin/main.ml`, ~229 LoC: WebAuthn → P-256 verify, CBOR/COSE attestation parse, DER ECDSA decode, direct Hacl P-256 verify). Under Option A, the verification primitive is Michelson-only — reaches TezLink for free; for v1-launch Etherlink (EVM), the function is bridged at the kernel level if needed.

- **Coordination asks.** Two inputs from the L2 teams shape v1 directly:
  1. **Gas-efficiency feedback** on the SA mechanism (especially Mldsa44 under `auth_gas_cap = 1_000_000`) — this is the gate for the future Etherlink-adopts-Michelson-for-accounts path. Tighter gas → wider future portability.
  2. **OC6 Option A vs C** — does Etherlink's kernel need direct `lib_crypto` access for passkey verification at v1 launch (pushes Option C), or is the v1-aliasing-then-future-Michelson path acceptable (Option A becomes the simpler choice)?

### For indexer / explorer teams

- **RPC versioning.** Switch from `/manager_key` (single pk) to `/manager_keys` (named map) once `template_tag` exists for the queried account. `/manager_key` ring-of-N returns HTTP 410 + pointer to `/manager_keys`.
- **"Is account revealed?"** predicate: substitute to `template_tag exists` post-SA.
- **Operation-format extension.** Stateful-account manager ops carry a version byte selecting envelope variant; the named envelope adds a `key_name` field. data_encoding handles serialization.

---

## Appendix A — Glossary

- **Authenticator.** The Michelson contract attached to an implicit account post-SA-V1. Two surfaces against the same code: a `%authorize` view (auth) and admin entrypoints (call).
- **`%authorize`.** Reserved Michelson view. `(op_digest, witness) → bool`. Reads KeyRing storage, never writes. Invoked by the protocol at the validity-phase auth gate via the existing view-execution machinery.
- **`op_digest`.** 32-byte protocol-computed Blake2b commitment over `(domain_separator, chain_id, account_address, template_tag, counter, canonical_bytes(op_or_batch))`. Per batch. The new payload that wallets sign.
- **KeyRing.** v1's only template. `(map<name, key_entry>, version_latch)`.
- **`template_tag`.** 1-byte identifier of the active template (`KEY_RING_V1` in v1).
- **`witness`.** Per-op authenticator input. For KeyRing: `(key_name, signature_bytes)`. For passkey envelope: `(key_name, (authenticatorData, clientDataJSON, sig))`.
- **`version_latch`.** One-way per-account bool. `false → true` when a successful admin entrypoint produces `|ring| ≥ 2`.
- **Self-Transaction.** `Transaction` op with `source = destination`. The standard shape for admin calls.
- **OIDC-derived key (US-1).** Private key whose secret material is bound to the user's identity-provider authentication via MPC or OIDC+ZK. Web3Auth is one widely deployed integration of the pattern.
- **AT-suffix convention (§4 acceptance).** Numeric IDs (`AT1.1`, `AT2.2`, `AT3.4`) are end-to-end *domain* behaviors — what the user can do, observable at the wallet/UX layer. `.M*` IDs (`AT1.M1`, `AT2.M1`, `AT3.M3`) are *mechanism-level* invariants verified by the protocol — observable in storage, RPC responses, or operation outcomes. The two are independent: a mechanism-level AT can hold while a domain-level AT fails (e.g., wrong wallet UX), and vice versa (e.g., wallet papers over a protocol bug).

---

## Appendix B — Prior-art adoption (table)

What v1 takes, adapts, or rejects. Each row is the distillation of one or more years of design iteration in another ecosystem (see §1 "Compact by inheritance" for the multi-year arcs). One-paragraph per-system summaries → [companion-spec.md](https://hackmd.io/BQl0s7flTFOvW9S-xl0VDw) §7.

| Pattern | Source | Status | Where in v1 |
|---|---|---|---|
| Predicate authenticator (`bool` over storage) | Internal Option A memo; ERC-4337; Aptos AIP-104 | Adopted, narrowed to view shape | §3.1 — view shape; per-account counter handles replay safety, no `new_state`. |
| Account-as-contract with admin entrypoints | TON Wallet v5 (July 2024) | Adopted | §3.1, §3.3. |
| Protocol-enforced validation sandbox | zkSync system contracts; ERC-7562 | Adopted | §3.8 — protocol-enforced, not off-chain bundler convention. |
| Slot-association isolation | ERC-7562 | Adopted, structural | §3.1 — view shape ⇒ no auth-phase write surface ⇒ no slot-association ambiguity. |
| Determinism in auth (no `NOW`/`LEVEL`/`SOURCE`) | Starknet `__validate__`; ERC-4337 | Adopted | §3.8 forbidden-instruction list. |
| Hard validation gas cap (500 k anchor) | ERC-4337 `verificationGasLimit` | Adopted, raised to 1 M | §3.8 — Mldsa44 worst-case headroom. |
| Lazy migration on first signed action | EIP-7702 (Pectra 2025) — concurrent precedent | Adopted | §3.6 — independent decision; one-shot vs EIP-7702's per-tx delegate. |
| Scheme-byte / opaque-signature boundary | Sui multi-sig; Aptos auth-key | Adopted | §3.7. |
| Validate / execute split | Starknet `__validate__` / `__execute__` | Adapted | §3.1 — view + entrypoint in one Michelson contract; Michelson-namespace separation. |
| WebAuthn / P-256 verifier | RIP-7212; EIP-7951 (Fusaka 2025) | Adapted, scope is OC6 | §3.3 / §3.8; primitive shape is OC6 — three options. |
| BLS PoP at registration | Aptos `rotate_authentication_key`; standard PoP | Adopted for BLS | §3.3 (`%add_key` for BLS keys). |
| Dual-sign on non-BLS rotation | Aptos `rotate_authentication_key` | Rejected v1, queued v2 | Onboarding complexity; lands with weighted multisig. |
| Counterfactual `address = H(code)` | CREATE2; ERC-4337 | Rejected v1, queued v2 | `tzx = H(code, storage)` is independent v2 work. |
| Native weighted multisig | Flow (2020) | Rejected v1, queued v2 | `key_entry` reserves weight / threshold_share fields; auth predicate enforces in v2. |
| Per-key replay counters | NEAR; Flow | Rejected v1, queued v2 | Q6 — v1 reuses existing per-account counter. |
| Cross-account fee sponsorship | ERC-4337 paymasters; NEAR `DelegateAction`; Aptos AIP-39 | Rejected v1, queued v1.1 | `fee_auth_payload` shape reserved in spec. |
| Arbitrary user-Michelson authenticators | Generic Ethereum smart-account designs | Rejected v1 and v2 | v3 mechanism (synthetic ops or generic-observation registry) required first. |
| Per-RP origin / rpId pinning at protocol layer | WebAuthn L2 §5.1.3 / §5.1.4 | Rejected | Q10 — wallet/RP layer concern; chain-binding via `challenge == op_digest`. |

> **Cancel-by-any-key affordance** (originally a candidate novel SA-V1 mechanism for `%cancel_update_authenticator`) is **removed**: `%update_authenticator` itself is not part of v1 (D12). The closed-template + protocol-amendment-for-template-changes posture eliminates the need.
