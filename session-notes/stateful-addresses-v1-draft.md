# [DRAFT] Stateful Addresses v1

## Overview

Today on Tezos, an implicit account's manager authorization is bound to the public key revealed for that account. That key cannot be rotated or extended with additional manager keys while preserving the same address. As the ecosystem adds new schemes (passkeys, post-quantum Mldsa44, BLS aggregation) and new wallet patterns (social-login via OIDC-derived keys), this binding becomes the constraint that blocks v1 user experiences across the board.

We propose **Stateful Addresses (SA)**: each implicit account carries a small Michelson contract — the *authenticator* — that decides whether a manager operation is authorized. v1 ships exactly one closed authenticator template: a **KeyRing** holding `(name → public_key)` entries, with admin entrypoints to add and remove keys. The address is preserved. SA-v1 keeps identity binding off-chain: OIDC validation and WebAuthn user-presence ceremonies happen in wallets and identity providers. The protocol only verifies cryptographic signatures against keys already enrolled in the KeyRing.

| Use case | What it unlocks |
|---|---|
| **US-1** Social-login | OIDC-derived key as a first-class signer on the user's tz1 — no relayer in the trust path |
| **US-2** PQ migration | Add tz5 / Mldsa44 to an existing tz1; sign with either; retire tz1 |
| **US-3** Native passkey | WebAuthn / P-256 envelope with multi-device support; recovery via a second key |

**On social-login (US-1).** "Social-login" here is the "Sign in with Google / Apple / X" flow users know from web2 apps. The protocol behind those flows is **OpenID Connect (OIDC)**: an identity provider (Google, Apple, …) issues a signed assertion that the user is who they claim to be. To turn that assertion into a Tezos signing key *without* trusting a relayer to act on the user's behalf, wallets use cryptographic constructions that bind a private key to the OIDC session — typically threshold MPC (the key is split across shares, one of which the user only obtains by completing the OIDC login) or OIDC-plus-zero-knowledge (a proof that a valid OIDC token authorizes use of a derived key). Web3Auth is the most widely deployed integration of these patterns today. The user experience is "I logged in with Google, my wallet works" — no seed phrase to manage, no application-layer relayer in the trust path. SA-V1 makes the resulting derived key a first-class signer on the user's tz1, alongside any other keys (hardware wallet, passkey, …) the user enrols.

This document presents the motivation and constraints (§1), the actors and what changes for them (§2), the protocol mechanism (§3), three end-to-end walkthroughs (§4), open decisions (§5), and the security posture (§6).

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
- **Bounded auth gas.** Authentication runs under a hard gas cap; verifier cost is bounded regardless of the scheme (the worst-case verifier in v1 anchors the cap).
- **Decentralization preserved.** No new manager-operation tags; admin actions reuse existing `Transaction` infrastructure. Tags 116–119 stay available for future unrelated use.

### v1 scope

**In v1:**

- Closed KeyRing template only (single template; canonical source fixed at activation via the global-constants table).
- `%authorize` is a read-only Michelson view returning `bool`.
- Existing per-account manager-op counter reused for replay safety; no KeyRing-internal counter.
- `%add_key` / `%remove_key` via standard `Transaction` self-calls (no new manager-operation tags).
- Lazy migration on first post-activation manager op; legacy `Manager[pkh]` entry deleted atomically.
- Three end-to-end flows demonstrated: social-login (US-1), tz5 / Mldsa44 (US-2), native passkey (US-3).

**Not in v1:**

- Sponsored operations — v1.1
- State-mutating `%authorize` — v2
- Per-key replay counters — v2
- Weighted multisig — v2
- Counterfactual `tzx = H(code, storage)` addresses — v2; design
  sketched in [stateful-addresses-v2-counterfactual-addresses.md](stateful-addresses-v2-counterfactual-addresses.md)
- Arbitrary Michelson authenticators — v3

---

## §2 Actors

The account holder is the only actor whose protocol-visible state changes:

- Tz* address unchanged forever.
- After first post-SA manager op: account carries a KeyRing instead of a single manager pkh.
- Can `%add_key` / `%remove_key` via self-Transactions; multi-device, recovery-key, and PQ scenarios all use the same admin path.
- Per-account manager-op counter unchanged from today (used as anti-replay binding inside `op_digest` — the 32-byte per-op payload the wallet signs, defined in §3.2).

**Auth vs. identification.** SA-V1 changes only the *authorization* layer (who can sign for an account); it does not change the *identification* layer (what the account is). Each account's address remains fixed — the pkh of the first revealed key — and is the only receiving endpoint. Keys added later via `%add_key` are *signing keys* for the account, never addresses themselves: tez sent to `pkh(added_key)` lands at that separate pkh-keyed account, not the user's stateful account. Code-derived addresses that would let a user advertise one stable receiving endpoint regardless of which keys populate the ring (`tzx = H(code, storage)`) are explicit v2 work (§1).

---

## §3 Mechanism

### 3.1 Authenticator interface

Each implicit account carries a Michelson contract exposing two surfaces:

- **`%authorize` view** (auth-mode, read-only). Signature `(op_digest, witness) → bool`, where `op_digest` is the 32-byte payload the wallet signs (defined in §3.2) and `witness` is the signature envelope (§3.7). Invoked by the protocol at the validity-phase auth gate using the existing view-execution path (the same one `/run_view` uses). Reads the KeyRing storage; never writes.
- **Admin entrypoints** (call-mode, standard Michelson). `%add_key`, `%remove_key`. Invoked via standard `Transaction` self-calls (`source = destination = account`). Execute in the apply phase under standard Michelson semantics.

`%authorize` and admin entrypoints occupy disjoint Michelson namespaces (view vs entrypoint), so call-mode invocation of `%authorize` is impossible by construction — no runtime guard needed.

> **Decision.** `%authorize` is a Michelson view returning `bool`, not an entrypoint returning `(bool, new_storage)`. *Why:* replay safety lives in the existing per-account counter (§3.4), so no auth-phase write is needed.

### 3.2 op_digest

The 32-byte commitment the protocol computes per manager op (or per batch). **`op_digest` is the new payload that wallets sign for stateful-addressed accounts.** Michelson never computes the digest; the protocol does, and the wallet recomputes locally to sign.

```
op_digest = Blake2b(
    "TZX_AUTH_V1"               (* domain separator *)
  ‖ chain_id                    (* cross-chain replay guard *)
  ‖ account_address             (* cross-account replay guard *)
  ‖ template_tag                (* binds active template *)
  ‖ counter                     (* existing per-account manager-op counter *)
  ‖ canonical_bytes(op_or_batch)
)
```

`canonical_bytes(op_or_batch)` denotes the canonical binary serialization of the operation (or batch) under Tezos's existing `Operation.encoding` — the same machinery used today for op-hash computation and the legacy signing payload, reused here unmodified.

The domain separator and `template_tag` version different things and can evolve independently: the domain separator (`"TZX_AUTH_V1"`) isolates SA-V1 digests from the rest of the Tezos hash universe and is bumped when the *digest layout itself* changes (e.g., a future field for sponsorship); `template_tag` distinguishes between *authenticator templates* under the same digest layout (constant in v1, bumped if a v2 template — say weighted multisig — ships).

Scope: per batch. A batch of N manager ops shares one `op_digest`; each op carries an independently-encoded witness.

> **Decision (locked).** Protocol-computed digest, not Michelson-computed. *Why:* Michelson computing the digest itself would reproduce protocol logic in template code with risk of divergence.

### 3.3 KeyRing template (v1's only template)

```
type key_entry = { pk : public_key }

type key_ring_storage = {
  ring          : map<string, key_entry>;  (* name → entry, 1 ≤ |ring| ≤ max_keys_per_ring *)
  version_latch : bool;                    (* one-way: false → true *)
}
```

Auth body (view): `(op_digest, witness) → bool` where `witness = (key_name, signature_bytes)`. Look up `key_name` in `ring`; verify the signature against `op_digest` using the scheme indicated by the entry's public key; return the verification outcome.

The admin entrypoints (§3.1) maintain the ring invariants `1 ≤ |ring| ≤ max_keys_per_ring` (§3.8) and the per-name length bound (§3.8): `%add_key` rejects a duplicate `name` and a ring already at the size cap; `%remove_key` of the only entry fails (lockout prevention). Names may be reused across distinct entries; duplicate `pk` across entries is permitted.

Every stateful-addressed account runs the same Michelson code — the KeyRing body (`%authorize` view plus `%add_key` / `%remove_key` entrypoints). Only the storage (the ring entries and `version_latch`) varies per account. To avoid duplicating the code blob in every account, SA-V1 reuses Tezos's existing **global-constants table** (introduced in protocol Hangzhou, Dec 2021): a Micheline expression can be registered once under its Blake2b hash, and any contract can reference it via the `(constant "<hash>")` form, which the runtime expands by looking the hash up in the table.

Concretely: at SA-V1 activation, the protocol registers the canonical KeyRing source under a fixed hash `KEY_RING_V1_HASH`. Each stateful-addressed implicit account then stores its code as the single expression `(constant "<KEY_RING_V1_HASH>")` — roughly 50 bytes per account (the hash plus the wrapper), instead of the ~4 KiB an inline copy of the body would take. Registration is a protocol action performed once at activation; no user pays storage burn for it.

The bytes follow the existing CPMM / liquidity-baking embedding pattern: the canonical binary is pasted as a hex literal in a dedicated `lib_protocol/` module, alongside the source `.tz` in `lib_protocol/contracts/` and a regression test that round-trips the binary through the parser. The hash is `Script_expr_hash.hash_bytes` of the canonical Micheline encoding — the same machinery used by today's `Register_global_constant` operation.

> **Decision (locked).** Canonical KeyRing source via global-constants table. *Why:* reuses a production-tested Tezos mechanism (4 years on mainnet) with no net-new storage layer.

### 3.4 Counter and anti-replay

Anti-replay is **cryptographic**, via the existing per-account manager-op counter binding into `op_digest`:

- The counter is part of `op_digest` (§3.2).
- The manager counter remains protocol-managed as today; SA-V1 preserves the existing bump semantics (per-account counter increments by exactly 1 per included manager op — whether apply succeeds or fails, the bump fires whenever a fee is debited; wallet reads `next_expected` via `/contracts/<addr>/counter` and matches it in the signed payload).
- Each signed witness commits to a specific counter value → single-use.

The KeyRing template carries no counter field of its own. SA-V1 introduces no new replay-safety machinery: stateful and non-stateful accounts share the same counter mechanism. This is also what lets `%authorize` be a view rather than a state-mutating entrypoint (§3.1) — there is no KeyRing-internal state to bump on each op.

> **Decision (locked).** Reuse the existing per-account counter; no KeyRing-internal counter in v1. *Why:* the per-account counter already serves replay safety today; introducing a second one would duplicate machinery.

### 3.5 Validation and apply phases

For each manager op whose source is a stateful account, the protocol runs two phases. Steps that carry over from today's manager-op flow are tagged **as today**; everything else is new in SA-V1.

**Validation phase** (no balance change, no storage write):

1. Parse op header; check envelope version against `version_latch` (§3.7) — reject `Encoding_version_downgrade` on mismatch.
2. Counter check (`op.counter == next_expected`) — **as today** (§3.4).
3. Resolve authenticator (read-only): use `Authenticator[address]` if it exists; otherwise project a one-entry ring from the legacy `Manager[pkh].pk`, or read `pk` from a Reveal op for an unrevealed account (§3.6).
4. Compute `op_digest` (§3.2); decode witness; resolve key by `name`.
5. Invoke the `%authorize` view with `(op_digest, witness)`, capped by `auth_gas_cap` (§3.8). Returns `bool`; never writes. On `false`, the op is Permanent-invalid (`Auth_returned_false`), no fee.

**Apply phase** (entered on `%authorize = true`):

6. Debit fee, advance counter — **as today** (§3.4).
7. If the authenticator did not exist at validation time: install `Authenticator[address] = KeyRing({"default": pk})` and atomically delete the legacy `Manager[pkh]` entry (§3.6).
8. Run op-specific effects — **as today**. Failure rolls back effects but keeps the fee. No auth-storage commit step (the view is pure).

**Consensus-layer carve-out.** Non-manager operations (consensus attestations, pre-attestations, denunciations, slashing application) do not engage the auth gate — they continue under existing semantics. Bakers' consensus keys are independently managed via `Update_consensus_key` are orthogonal to KeyRing membership; bakers' own *manager* ops (including `Update_consensus_key` itself) do route through `%authorize` like any other source.

### 3.6 Lazy migration

Existing tz1/tz2/tz3/tz4/tz5 accounts acquire the authenticator on first post-upgrade manager op. Resolution order:

1. `Contract.Authenticator[address]` exists → use it.
2. Else `Contract.Manager[pkh] = Public_key pk` → install `KeyRing({"default": pk})` lazily; use it. The legacy `Manager[pkh]` entry is **explicitly deleted** atomically with the install.
3. Else → unrevealed.

The legacy three-way split of the `Manager` entry is `None` / `Hash _` (allocated but never revealed — pkh known, pk not yet committed) / `Public_key _` (revealed). Branch (2) above matches only the `Public_key` case; both `None` and `Hash _` fall to branch (3) and are treated as unrevealed — they continue under the existing pre-SA Reveal-then-act flow, which post-SA installs the KeyRing directly (no legacy `Manager` write).

No mass migration at activation.

> **Decision (locked).** Lazy install on first-touch + atomic legacy-entry delete. *Why:* avoids activation-block mass writes (operationally risky for millions of accounts), opt-in by feature use rather than by explicit op.

### 3.7 Signature encoding

Two envelope variants, both produced via the standard `data_encoding` machinery:

- **Legacy single-signature envelope** — bytes-identical to today's `Signature.t`. Used by single-key accounts (KeyRing of size 1).
- **Named envelope** `(key_name, signature_bytes)` — used by multi-key accounts.

`signature_bytes` is the algorithm output, but its *shape* is scheme-dependent:

- For non-passkey schemes (Ed25519, Secp256k1, P-256, BLS, Mldsa44), it is a flat byte blob — the direct signature over `op_digest` (sizes: 64 B for Ed25519/Secp256k1/P-256, 96 B for BLS, ~2420 B for Mldsa44).
- For passkey entries (US-3), the authenticator does not sign `op_digest` directly; it signs `authenticatorData ‖ SHA256(clientDataJSON)` (with `clientDataJSON.challenge == base64url_nopad(op_digest)`). The verifier needs all three pieces to reconstruct the signed bytes, so the `signature_bytes` slot carries the WebAuthn assertion triple `(authenticatorData, clientDataJSON, sig)` rather than a single blob — see §4.3.

A per-account `version_latch` (one-way bool, false → true) flips on the first successful admin entrypoint that produces `|ring| ≥ 2`. Once true, the legacy envelope is rejected for that account (`Encoding_version_downgrade`), even if the ring later shrinks back. A three-protocol-upgrade dual-accept window precedes any deprecation hardening.

Non-manager ops (consensus, denunciations) always use the legacy envelope.

> **Decision (locked, D6).** Per-account one-way `version_latch`. *Why:* once an account has been multi-key, the legacy envelope is ambiguous (no key identifier) and named-envelope-only is the simpler invariant. A *latch* (vs a dynamic `if |ring| ≥ 2` check) makes the envelope contract *monotonic* for the ecosystem: wallets, hardware signers, and indexers don't have to track ring history to know whether legacy is acceptable — once the bit flips, named-only forever, even if the ring later shrinks back. (Counter binding in `op_digest` already closes the literal replay window of "add key → sign legacy → remove key", so the latch's primary value is contract stability rather than replay closure.)

### 3.8 Hard caps

`%authorize` is a Michelson view, structurally read-only (no `TRANSFER_TOKENS` / `CREATE_CONTRACT` / `EMIT`). Determinism across mempool simulation and block inclusion is a property of the closed KeyRing template body itself — verifiable by one-shot audit of the canonical source registered under `KEY_RING_V1_HASH`, since v1 ships a single template.

Hard caps:

| Cap | Value | Rationale |
|---|---|---|
| `auth_gas_cap` | TBD (initial benchmarks: ~15 k) | Benchmark-driven: locked by measuring the worst-case verifier in v1 under the Tezos gas model and adding a safety margin. Initial benchmarks indicate the worst-case is BLS verification (not Mldsa44 as initially assumed) and lands around 15 k gas, leaving ample apply-phase headroom under `hard_gas_limit_per_operation`. Final value must also fit a per-block aggregate budget against spam-witness floods (OC2). |
| `max_keys_per_ring` | 16 | Multi-device + recovery-key user (~12 keys) with headroom; keeps admin-mode iteration cheap. |
| `max_key_name_length` | 32 bytes | Bounds the only variable-length field in the storage (`name : string`); `pk` is format-bounded by scheme. Enforced in the `%add_key` body. With `max_keys_per_ring`, this implies a derived per-account storage bound of ~25 KiB worst case (16 × (32 B name + ~1312 B Mldsa44 pk + map overhead)). |

The canonical KeyRing source itself is fixed at activation; its size is bounded once at registration time, not per-account.

---

## §4 Walkthroughs

Each walkthrough exercises one use case end-to-end against the §3 mechanism. Happy path + selected error cases + acceptance criteria.

### 4.1 US-1 — Social-login

**Scenario.** User signs in with Google. The wallet derives a private key bound to that identity. The derived key lands as a regular entry in the account's KeyRing — same shape as any other key. The user signs their first manager op directly with the OIDC-derived key, with no application-layer relayer in the trust path.

**Sequence (happy path — first-time onboarding).** Steps 1–4 run once, on first use of the wallet for this account. On any subsequent sign-in, only step 1 repeats: the OIDC flow re-establishes access to the same derived `pk`, and the wallet uses it to sign manager ops directly (no Reveal, no `%add_key`).

1. User taps "Sign in with Google" in a freshly-installed wallet. The OIDC flow runs; the wallet's MPC/ZK construction derives `pk` for the first time.
2. Wallet sends a Reveal op for `pk` against the user's not-yet-revealed tz1 address.
3. Protocol applies Reveal under §3.6 lazy install: writes `Authenticator[address] = KeyRing({"default": pk})`, no legacy `Manager` write.
4. Wallet prompts for a **recovery key** (hardware wallet / second device passkey). User enrols it via `%add_key("recovery", recovery_pk)`. Self-Transaction signed by `default`. `version_latch` flips to `true` (|ring| = 2). Subsequent legacy envelopes for this account are rejected.
5. User can now sign manager ops from either key.

**Selected error case.**

- *E1.5 — User loses access to OIDC account post-onboarding.* If the user has the recovery key (mandatory wallet-side prompt), they sign `%remove_key("default")` from the recovery key and re-enrol the OIDC-derived key. Without a recovery key, they're locked out — which is why the wallet must refuse single-key OIDC onboarding (AT1.2 below).

**Race condition.**

- *R1.1 — Reveal vs leaked OIDC share.* User's first funded op (Reveal) is in the mempool; concurrently an attacker compromises the OIDC share and submits a competing Reveal. Mitigation: first-Reveal-wins (mechanically, the second Reveal hits an already-installed authenticator and is rejected). If user lands first, attacker locked out. If attacker lands first, user recovers per E1.5 (recovery-key path), assuming AT1.2 was honoured.

**Acceptance.**

- *AT1.1.* User can sign their first manager op directly with the OIDC-derived key, without an application-layer relayer in the trust path.
- *AT1.2* (beta-posture gate). Wallet refuses to complete onboarding without enrolling at least one recovery key in addition to the OIDC-derived key.
- *AT1.3.* After first Reveal of an OIDC-derived `pk`: `template_tag = KEY_RING_V1`, ring = `{"default" → web3auth_pk}`, `version_latch = false`, `Manager[pkh]` entry absent.

### 4.2 US-2 — PQ migration (tz5 / Mldsa44)

**Scenario.** A tz1 user wants to add a tz5 (Mldsa44, post-quantum) key alongside their existing tz1, sign with either, and eventually retire the tz1 once they're confident. No new account, no balance migration, no address change.

**Sequence (happy path).**

1. User enrols tz5 key: signs `%add_key("pq", tz5_pk)` from `default` (tz1). Self-Transaction. `version_latch` flips to `true` (|ring| = 2).
2. User signs the next manager op from either tz1 or tz5 (single-key-authorizes).
3. Once confident in tz5: signs `%remove_key("default")` from `pq` (tz5). Now tz5 is the only signing path.

**Acceptance.**

- *AT2.1.* User can add a tz5 key to their tz1 account and sign the next manager op from either key, without delay.
- *AT2.2.* User can retire the tz1 key by signing `%remove_key("default")` from the tz5 key.
- *AT2.3.* After `%add_key("pq", tz5_pk)`: ring contains both entries; `version_latch = true`; legacy envelopes for this account are rejected.

### 4.3 US-3 — Native passkey

**On WebAuthn.** A "passkey" is the user-facing name for a credential managed under the **WebAuthn** standard (W3C). The private key lives on the user's device (phone, laptop, hardware security key) and never leaves it; the user proves possession via a local biometric check or PIN. A WebAuthn signing ceremony (an "assertion") produces a triple `(authenticatorData, clientDataJSON, sig)`:

- **`authenticatorData`** — bytes produced by the authenticator (the device). Includes a hash of the relying-party identifier, a bitfield of flags (notably `UV` — User Verification, set when the user was actually checked via biometric or PIN, not just touch/presence), and a counter.
- **`clientDataJSON`** — a JSON object produced by the *client* (the browser, app, or wallet driving the ceremony). Contains `type` (e.g. `"webauthn.get"` for an assertion / signing vs `"webauthn.create"` for registration), `challenge` (the value the relying party asked to be signed — for SA-V1, this is `op_digest`), and `origin` (the calling site's URL).
- **`sig`** — the cryptographic signature, produced by the authenticator over `authenticatorData ‖ SHA256(clientDataJSON)`. For SA-V1 this is produced using ECDSA-P-256.

The verifier reconstructs the signed bytes and checks the signature against the enrolled passkey public key, then validates that `type`, `challenge`, and `flags.UV` carry the expected values.

**Scenario.** User enrols a passkey (biometric WebAuthn ceremony on phone) and signs the next manager op with face/touch verification — no separate password or key file. Multiple passkeys per account (one per device); add and remove without protocol upgrade. Recovery via a second key (typically a hardware wallet).

**Sequence (happy path).**

1. User enrols passkey: WebAuthn ceremony produces an ECDSA-P-256 public key. Wallet signs `%add_key("phone", passkey_pk)` from `default`.
2. User signs the next op: WebAuthn assertion ceremony produces `(authenticatorData, clientDataJSON, sig)`. Wallet wraps this as the witness; sends the op.
3. Protocol invokes `%authorize`; the view delegates to a passkey-verification primitive (call site depends on OC4 closure). The verification reconstructs the signed bytes (`authenticatorData ‖ SHA256(clientDataJSON)`), checks the ECDSA-P-256 signature against the enrolled `passkey_pk`, and validates `type == "webauthn.get"`, `challenge == base64url_nopad(op_digest)`, `flags.UV == 1`. Returns `true`.

**Selected error case.**

- *E3.4 — `flags.UV = 0`.* Verification rejects. UV is mandatory at the protocol level.

**Acceptance.**

- *AT3.1.* User can enrol a passkey and sign the next manager op from the phone with face/touch verification.
- *AT3.2.* User can lose their phone and recover via the hardware-wallet ring entry, signing `%remove_key("phone")`.
- *AT3.3.* Wallet refuses passkey-only onboarding (must enrol a recovery key alongside).
- *AT3.4.* `flags.UV = 0` envelope is rejected by the passkey-verification primitive.

---

## §5 Open consults

- **OC1 — Hostile-takeover lockout.** With the current `%remove_key` semantics, a single compromised key can evict every other key from the ring: attacker steals key X, calls `%remove_key(Y)` for every other Y, ending with `ring = {X}` under attacker control while the legitimate user is locked out. The `|ring| ≥ 1` invariant (§3.3) does *not* address this — the attacker leaves a one-entry ring, it just isn't the user's. Two options:
  - *A* (current default): accept the vector; rely on v2 weighted multisig (N-of-M threshold) to make single-key compromise non-fatal once it ships.
  - *B*: restrict `%remove_key` to remove only *the signing key* (key X can only `%remove_key("X")`). To evict another key, the user must sign with two different keys in sequence. Closes the hole. UX cost: a user who *suspects* a key is compromised can no longer revoke it from a healthy key — they must sign the revocation with the suspect key itself, which they may no longer trust or control. Implementation cost: the `%authorize` view returns only `bool`, so the apply-phase `%remove_key` body doesn't natively know *which* key authorized the call; threading "the signing key identity" from validation into apply requires extra mechanism (currently absent from the pure-view design, §3.1).

- **OC2 — Per-block aggregate auth-gas budget.** With `auth_gas_cap` benchmarking around 15 k (§3.8), the per-op composition with `hard_gas_limit_per_operation` is no longer a concern (apply-phase headroom is ample). What remains open is whether the protocol needs a per-block *aggregate* cap on auth-phase gas, to bound the cost of a flood of auth-failing ops (no fee charged on `false`, but auth gas still spent at validation). Open: aggregate value, and mempool / block-construction enforcement strategy.

- **OC3 — Cross-app credential confusion (WebAuthn rpId pinning).** WebAuthn's standard isolation between sites relies on the authenticator including a hash of the relying-party identifier (rpId — roughly, the domain the credential was registered under) inside `authenticatorData`, and the verifier checking that hash against its own expected rpId. For SA-V1, the question is whether the protocol should enforce this rpId check (binding each KeyRing entry to a specific rpId at registration), or rely on the cross-cutting bindings already in place. Two options:
  - *A* (current default, lean): accept. The `op_digest` already binds `chain_id` and `account_address` into the challenge, so a signature is only valid for one specific op on one specific account on one specific chain — cross-app reuse cannot land a malicious op. The browser/OS layer also prevents cross-domain misuse at the authenticator boundary (the device only signs over an `authenticatorData` whose `rpIdHash` matches the legitimate calling origin). No per-entry rpId stored at the protocol level; the ecosystem isn't forced to coordinate on a canonical SA-V1 rpId.
  - *B*: per-entry rpId pinning. Each passkey-kind KeyRing entry carries the rpId (or its hash) it was registered under, and `%authorize` checks `authenticatorData.rpIdHash` against it. Adds ~32 bytes per passkey entry, plus a verification step. Forces ecosystem coordination on what rpId(s) wallets sign under (single canonical `tezos.com`-style? per-wallet?). Closes a residual hypothetical: a passkey accidentally bound to a non-Tezos RP whose challenges might one day collide with a valid `op_digest` — collision-infeasible at honest parameters, but pinning makes it structurally impossible.

- **OC4 — Passkey-verification primitive scope.** Three options on the table; team round-2 lean is Option C.
  - *A:* Dedicated `CHECK_PASSKEY` Michelson primitive. Optimized native verification, small KeyRing footprint. Bakes WebAuthn shape into the protocol.
  - *B:* Generic `CHECK_P256_RAW` Michelson primitive + Michelson WebAuthn reconstruction. More agnostic on WebAuthn shape; heavier KeyRing source; Michelson-side parser audit risk.
  - *C:* `lib_crypto/passkey.ml` function + thin Michelson wrapper. Callable from non-Michelson OCaml contexts (rollup kernels, signer harnesses, conformance test runners) in addition to Michelson.

- **OC5 — Authenticator state on drain-and-refund.** When an implicit account's balance reaches zero and the protocol deallocates it (`Contract_storage.delete`), pre-SA-V1 the `Storage.Contract.Manager` slot is removed — so a later refund leaves an unrevealed account that has to be Revealed again before it can sign. Under SA-V1, the authenticator's `Storage.Authenticator.{Code, Storage}` could either follow the same fate (clear on drain) or persist across the drain/refund cycle. Two options:
  - *A* (current implementation): persist. `delete` removes `Spendable_balance` / `Counter` / `Manager` (if still present) but leaves `Storage.Authenticator.*` intact. A drained-and-refunded account immediately resumes with its prior keyring; no Reveal needed. Matches the "address has a persistent identity, not just a hash of a key" framing — once an authenticator is registered, the address *is* that keyring. Storage burn is paid once at install and never refunded. **Consequence:** if Alice enrolled Bob in her keyring before draining the account, Bob retains signing rights over any future refund of that address, even after Alice intended to "close" it.
  - *B*: clear. `delete` also removes `Storage.Authenticator.*`, refunding the paid-storage bytes. Re-funding the address creates a fresh account; the next manager op installs a new authenticator under the §3.6 lazy-install path (paying the storage burn again). Matches pre-SA-V1 "drain truly resets the account" semantics. **Consequence:** to "really" close an SA account, the owner only needs to drain the balance; they don't have to remember to clear the keyring first. Lost co-signer access is the price.

  Either option is internally consistent; the spec currently does not address this case (§1 v1 scope and §3.6 only specify behaviour for address stability across *key rotations*, not across drain/refund). The choice has minor storage-economics implications (option B refunds bytes on drain) and a security-UX trade-off (option A retains co-signer access across refund; option B does not).

---

## §6 Security posture

**Threat-model summary.** The auth gate runs as a gas-capped Michelson view; determinism is a property of the closed KeyRing template, audited once at activation. Replay safety is cryptographic, via the existing per-account counter binding into `op_digest`. Admin entrypoints follow standard self-Transaction semantics (no auth-phase write surface). Lazy install is atomic with legacy-entry delete (no half-state window). The single sustained DoS vector is the spam-witness auth-gas attack (see OC2).

**Key invariants** (each enforced by the §3 subsection in parens):

- Replay safety — counter-binding in `op_digest` (§3.4).
- Downgrade attack closed — `version_latch` one-way (§3.7).
- Lockout prevented — `|ring| ≥ 1` enforced on `%remove_key` (§3.3).
- Atomic migration — lazy install deletes legacy entry atomically (§3.6).
- Template substitution foreclosed — `KEY_RING_V1_HASH` fixed at activation (§3.3).
- View-shape write discipline — `%authorize` is a view (§3.1).

---

## Appendix — Per-field rationale for `op_digest`

The argument that the digest defined in §3.2 is the right shape rests on two questions: for each field, what attack opens if it is removed (necessity); for the set of fields together, are all replay/confusion vectors closed (sufficiency).

### Necessity

| Field | Without it, the attack |
|---|---|
| `"TZX_AUTH_V1"` (domain separator) | A Blake2b hash of a non-SA Tezos payload (block hash, operation hash, contract storage hash, ...) could collide with a valid `op_digest`; a signature over `op_digest` would then double as a signature over that other payload. The legacy `Signature.t` watermark plays the same role for non-SA signatures. |
| `chain_id` | Cross-chain / cross-fork replay (mainnet ↔ fork ↔ testnet). Today's manager ops carry a `branch` field that transitively distinguishes chains via block-hash uniqueness, but that is a freshness mechanism rather than a clean chain identifier; explicit `chain_id` decouples SA-V1's cross-chain guarantee from `branch` semantics. |
| `account_address` | Cross-account replay where a key sits in two rings (e.g., the same hardware-wallet key enrolled in two stateful accounts). In current manager-op encodings, `canonical_bytes(op_or_batch)` already binds `source`, so this is defense-in-depth — explicit binding survives any future encoding change that omits an explicit source field. |
| `template_tag` | Cross-template re-interpretation at a future protocol upgrade: if v2 ships a second authenticator template, a v1-signed op without template binding could be re-interpreted under v2 semantics. Constant in v1; earns its keep at the next upgrade boundary. |
| `counter` | Replay of the same signed op on the same account. Single-use guarantee. |
| `canonical_bytes(op_or_batch)` | Trivially required — without the op contents, the signature authorizes nothing in particular. Encoded over the *whole batch* as a single canonical sequence so individual ops cannot be rebound to different containing batches. |

### Sufficiency (replay/confusion vector inventory)

| Vector | Closed by |
|---|---|
| Same op replayed (same chain, same account) | `counter` |
| Cross-chain replay | `chain_id` |
| Cross-account replay (same key in two rings) | `account_address` (with `source` in `canonical_bytes` as defense-in-depth) |
| Cross-template re-interpretation (post-v2) | `template_tag` |
| Op-content tampering | `canonical_bytes(op_or_batch)` |
| Hash collision with non-SA Tezos payload | `"TZX_AUTH_V1"` domain separator |
| Op-in-batch ↔ standalone-op confusion | `canonical_bytes` covers the whole batch as a single canonical sequence |

### Two cases where binding deliberately lives outside `op_digest`

- **Passkey scheme-specific bindings** (US-3): `flags.UV`, `clientDataJSON.type`, and the rpIdHash inside `authenticatorData` are bound by the passkey signing payload (`authenticatorData ‖ SHA256(clientDataJSON)`), not by `op_digest`. The protocol verifies them at the witness-decoding step (§4.3, OC3). `op_digest` is the protocol-level binding; scheme-specific bindings ride on top.
- **Sponsorship** (deferred to v1.1): when sender ≠ sponsor, a `fee_auth_payload` will need to bind so the source authorizes both the op and who pays.

### Underlying assumptions

1. `canonical_bytes(...)` is a true canonical encoding — no two distinct ops produce the same bytes. This is a property of Tezos's `Operation.encoding`, stable for years and inherited by SA-V1.
2. Blake2b-256 is collision-resistant at honest parameters.
