# [DRAFT] Stateful Addresses v2 — counterfactual `tzx` addresses

> **Implementation status (2026-06-04).** Implemented on
> `eugenz@tzx-poc-from-diane` (on top of !21555), protocol through
> client: `Account_hash` tzx case → triage → v2 ownerless template →
> `sender == destination` admin gate → `Init_account` (tag 116)
> repr/validate/apply → `compute tzx address` / `init tzx account` /
> tzx-aware transfer & keyring admin commands → unit + tezt e2e.
> Follow-ups landed 2026-06-04: spec reconciliation, For_auth
> fee sizing, install storage burn. Known gaps: passkey-on-bootstrap
> (rejected with a TODO; parked — see *Key selection* for the
> implementation fork), gas benchmark.

## Context

SA-v1 ships fixed pkh-derived addresses (tz1-5). Every account is born
from a `Reveal` op carrying a single public key; its address is the
Blake2b hash of that key, prefixed by the algorithm tag, and the
account's closed KeyRing authenticator is installed lazily at that
address on first reveal.

SA-v2 introduces a second address class for accounts whose identity
is derived from their *authentication policy* rather than from a
single signing-key algorithm. The address commits to (template,
initial storage, salt) and can be computed off-chain before the
account exists on-chain — a counterfactual scheme analogous to
Ethereum's CREATE2.

The tz1-5 class stays intact and unchanged: existing accounts keep
their addresses forever, and new pkh-derived accounts can still be
created via the existing `Reveal` op. v2 is purely additive.

## Goals

- **G1. Direct contract init.** A user can bring an account into
  being directly under an authenticator, without first revealing a
  single public key. The account's first op is the one that
  commits its keys.

- **G2. tzX-prefixed addresses for directly-initialized accounts.**
  The new account class has its own b58 prefix (`tzx`,
  `\006\162\039`, b58 number 36). Existing tz1-5 accounts keep
  their pkh-derived addresses; only directly-initialized accounts
  wear the `tzx` prefix.

- **G3 (TODO). Tezos X compatibility.** Counterfactual addressing is
  motivated by cross-VM account naming under Tezos X / Canonical
  Rollup. The design proposed here decouples address from signing
  algorithm, which is the necessary architectural move, but
  concrete protocol-level requirements for cross-VM accounts are
  not pinned down. Whether the v2 design as specified here is
  sufficient — or whether additional pieces (address-space
  coordination with rollup nodes, cross-VM bootstrapping rules,
  etc.) are required — remains open.

**Non-goal: aliasing.** A tz1-5 account does *not* gain a tzX alias.
The two address classes are disjoint: a given account has exactly
one address, derived under exactly one scheme. Cross-class equality
is structurally unrepresentable.

## Mechanism

### Address derivation

```
tzx = Blake2b-20(KEY_RING_V2_HASH ‖ initial_storage_bytes ‖ salt)
```

with `tzx(36)` b58 prefix `\006\162\039`. Inputs:

- **`KEY_RING_V2_HASH`** — the 32-byte global-constants identifier
  of the v2 KeyRing template, registered as a global constant at
  v2 activation. v2 ships its **own** template, distinct from v1's:
  it drops the `owner` field (see *Owner field* under Design
  decisions), so its storage type and bytes differ from v1's and
  `KEY_RING_V2_HASH ≠ KEY_RING_V1_HASH`. The two templates coexist
  in the global-constants table — v1 accounts keep referencing
  `KEY_RING_V1_HASH`, v2 accounts reference `KEY_RING_V2_HASH`.
- **`initial_storage_bytes`** — the canonical binary encoding of
  the initial Michelson storage value (the `keys` list — the v2
  template has no `owner` field), subject to the representation
  rule pinned in [Storage normalization for
  hashing](#storage-normalization-for-hashing--open) under
  Design decisions
- **`salt : bytes`** — user-supplied salt; rationale in
  Design decisions / Salt

The digest is Blake2b's *native* 20-byte output — the same digest
the tz1-5 pkh derivation uses, not a truncated Blake2b-256 (Blake2b
parameterizes the digest length into its IV, so the two are
domain-separated; an earlier revision of this note said "first 20
bytes of Blake2b-256", which the implementation deliberately does
not do). Yields a 36-character b58 representation.

### New manager-op

```
Init_account { code_ref : Script_expr_hash.t;
               initial_storage : Script_repr.lazy_expr;
               salt : bytes }
```

The op's source is the `tzx` address being committed. It is signed
with one of the keys committed in `initial_storage`; the signature
travels in the manager-op signature slot like any other
manager-op.

### Source field type

In v1, the manager-op `source` field is typed as a public-key
hash: tz1-5 only. v2 generalizes this field's type so it can
carry either a tz1-5 pkh or a `tzx` hash. The wire encoding for
`source` gains a new case for the `tzx` class, and downstream
consumers (validation, storage indexing, RPC services, indexers,
wallets) that interpret `source` need corresponding updates.

Implementation footprint of this change is non-trivial — the
v1 protocol has many identifiers, type signatures, RPC argument
names, and storage-table keys named in terms of "pkh" because
that's what `source` has always been. v2 renaming these to a
neutral term (e.g. "address" or "account id") is part of the
implementation scope; the spec assumes it happens.

**Status: satisfied upstream by !21555** ("Proto/Env: Abstract
implicit account representation"): `Account_hash` (lib_crypto /
env-V17) is the abstract account identifier,
`Contract_repr.Implicit` and the manager-op `source` carry it, and
the pkh→implicit_repr rename happened there. v2 only adds the tzx
case *inside* `Account_hash` (wire tag 5 in the pkh union; pkh
serializations stay bit-identical), so the protocol-wide ripple
this paragraph anticipated reduced to the `Forbidden.to_pkh`
escape-hatch sites, triaged separately.

**Alternative considered:** wire-level aliasing — keep
`source` typed as a pkh, give the tzX class a new 1-byte
algorithm tag in the existing pkh encoding union, and treat
both classes as if they were pkhs. Rejected: cross-class
aliasing is an explicit non-goal of v2 (see *Goals* above).
Code paths that destructure pkhs by algorithm tag would also
need special-case handling for the new tag, so the rename
footprint isn't really reduced.

**Alternative considered:** parallel optional field — add
`tzx_source : Tzx_hash.t option` alongside `source` in the
manager-op shell. Rejected: doesn't save the rename. "Which
is the account this op operates on?" becomes a derived
predicate that every consumer must compute (`tzx_source` if
present, else `source`), and the existing `pkh` naming
throughout the protocol still becomes misleading — it just
shifts from "the source" to "the pkh source slot."

(A third alternative — make `Init_account` a sponsored op
where the pkh `source` field holds a fee-paying tz1 — would
require a separate fee-delegation surface that is out of
scope for v2; see *Pre-funding* above.)

### Validation

Two checks at validate time:

1. **Address consistency.**
   `Blake2b-20(code_ref ‖ initial_storage_bytes ‖ salt) == source`
   (where `source` is the 20-byte address in the operation's
   source field — here a `tzx` hash; see *Source field type*
   above for the typing change v2 makes to that field).
2. **Signature.** The op's signature envelope names the signing
   key; validation extracts the named key from
   `initial_storage`'s keyring and verifies the signature on
   `op_digest` against it. The naming mechanism is the same as
   v1's envelope shapes (§3.7 of the v1 spec):
   - **Legacy single-signature envelope** → key stored under the
     reserved name `"default"`
   - **Named envelope** `(key_name, signature_bytes)` → key stored
     under `key_name`

   If the envelope names a key that is absent from
   `initial_storage`, validation rejects the op. See
   [Key selection for the Init_account signature](#key-selection-for-the-init_account-signature)
   below for a caveat about passkey signers on the bootstrap path.

### Apply

Install the authenticator at the `tzx` address by writing two
storage slots:

- `Storage.Authenticator.Code[tzx] = Prim(H_constant, [String <code_ref_b58>], [])`
  — the same 50-byte global-constants reference shape used in v1,
  pointing to `KEY_RING_V2_HASH`
- `Storage.Authenticator.Storage[tzx] = initial_storage` — verbatim

No counter is bumped (none exists before this op for the `tzx`
address); the operation's own counter establishes the account's
manager-op counter at the standard initial value.

Gas budget for `Init_account`: similar in shape to a `Reveal`
(one hash, one signature verification, two storage writes). Sized
to a rough over-estimate during initial implementation and pinned
later via benchmark.

### v2 KeyRing template

The v2 template is derived from v1's by removing the `owner`
field and the corresponding admin-authorization checks; everything
else (the `authenticate_manager` view, the envelope dispatch,
`%set_keys` / `%add_key` / `%remove_key` admin entrypoints minus
the `SENDER == owner` lines, the name-format validator, the
`max_keys` and `max_key_name_length` bounds) is unchanged from v1.

Concretely:

- **Storage type**: `list (pair string key)` — just the keys
  list, no owner pair
- **View `authenticate_manager`**: identical to v1's, since the
  view never reads `owner`
- **Admin entrypoints**: identical body to v1's, with the
  `SENDER == owner` assertion removed (the protocol now gates
  invocation; see *Owner field* under Design decisions)
- **Name-format validator and bounds**: unchanged from v1

The resulting Michelson is registered at v2 activation as a
global constant with identifier `KEY_RING_V2_HASH`; the v1
template stays registered under `KEY_RING_V1_HASH` for v1
accounts. The two coexist in the global-constants table
indefinitely.

### Pre-funding

`Init_account` pays fees from the account being committed. So the
`tzx` address must be pre-funded by a regular `Transaction` to
the counterfactual address before `Init_account` is submitted.
Receiving tez at an address that has no protocol state is already
how tz1-5 pre-funding works today (before the first `Reveal`), and
the same mechanism extends to tzX addresses.

This is a deliberate choice. The alternative — a sponsored-op
pattern where some other account pays fees on behalf of the
account being committed — would require a new fee-delegation
surface (separate `fee_payer` from `source`) and is out of
scope for v2. A future v2.x or v3 may introduce sponsored ops
independently; nothing in the v2 design here forecloses that.

### Backward compatibility

The existing `Reveal` op continues to handle tz1-5 accounts
unchanged. The two ops coexist with disjoint source-class
applicability:

- `Reveal` targets tz1-5 sources, carries a public key, and may
  carry a BLS proof of possession
- `Init_account` targets tzX sources, carries
  `(code_ref, initial_storage, salt)`

Validation is a two-arm dispatch on (op kind, source class) with
explicit rejection of cross-arm combinations: a `Reveal` against
a tzX source is invalid, and an `Init_account` against a tz1-5
source is invalid.

## Design decisions

### Salt — yes, as a wire-only field

v2's defining property is that the address is computable from
off-chain data alone. Same `(code, initial_storage)` therefore
yields the same `tzx` by construction. An explicit `salt : bytes`
on the wire lets users opt in to either:

- **Uniqueness:** random salt → fresh address even for identical
  configs (the common case)
- **Determinism:** fixed salt (e.g. all-zero) → same address
  across chains for cross-VM deterministic deployment

This is the Ethereum CREATE2 pattern. CREATE2 leans on the
deployer address for an implicit per-deployer salt, but in our
scheme the source *is* the new account being committed, so there
is no deployer parameter. Salt must be explicit.

The salt is part of the op payload but is **not** persisted in
`Storage.Authenticator.Storage`. Once the address is committed,
the salt has no further use; the address itself is the
commitment. Salt remains discoverable in the operation history
(receipts, indexers), but that's not a privacy claim — salt was
never security material.

For context: KT1 origination uses the operation-hash as an implicit
salt (`Origination_nonce = { operation_hash; origination_index }`),
which works because KT1 addresses are *not* counterfactual —
the originating op must exist and be hashed first. v2 tzx must
avoid op-hash dependence precisely to preserve the counterfactual
property.

### Hash input format

Hash exactly three concatenated byte strings, in order:

1. `KEY_RING_V2_HASH` — the 32-byte global-constants identifier
2. `initial_storage_bytes` — the canonical binary encoding of
   the initial Michelson storage (see *Address derivation* above
   for the representation rule)
3. `salt` — user-supplied salt

**Alternative considered:** hash the global-constants *reference
node* (`Prim(H_constant, [String hash_b58], [])`, ~50 bytes)
instead of the bare 32-byte template hash. Rejected: the node's
byte form depends on micheline encoding conventions and would
couple addresses to a serialization detail that may evolve.

**Alternative considered:** hash the *expanded* template
Michelson (~4 KiB) directly. Rejected: this adds ~4 KiB of hash
input for no security gain. The global-constants table already
content-addresses the template to the 32-byte `KEY_RING_V2_HASH`
that Option 1 hashes — the two options commit to the same
bytes; their resulting addresses differ, but neither commitment
is "stronger." The practical cost of hashing expanded bytes
surfaces at off-chain derivation time: a wallet or indexer
computing a `tzx` from `(initial_storage, salt)` would have to
carry the full ~4 KiB of canonical Michelson alongside its hash
function rather than a 32-byte constant.

### Storage normalization for hashing

`Micheline.canonical_encoding`
(`Script_repr.expr_encoding` in `script_repr.ml:41`) is canonical
at the AST level: a given Micheline tree has exactly one byte
encoding. But Michelson values can be represented in two forms
that are semantically equivalent yet structurally distinct:

- **Readable form** — base58 strings, e.g. `String "tz1abc..."`,
  `String "edpk..."`
- **Optimized form** — raw byte tags, e.g.
  `Bytes 0x00abc...` (1-byte algo tag + 20-byte hash for an
  Ed25519 pkh)

The two forms have different ASTs and therefore different
canonical encodings, yielding different `tzx` addresses for the
same logical storage. v2 must pin a rule for what the user
submits and what the hash consumes. The options:

1. **Require Optimized form on the wire.** Storage must arrive
   with ground-type values as `Bytes`; validation rejects
   Readable submissions. Pro: matches the on-chain steady state
   that admin-entrypoint mutations end up writing; smallest wire
   size. Con: users and off-chain address derivers must know the
   protocol's optimized encoding for each ground type.

2. **Require Readable form on the wire.** Storage must arrive
   with ground-type values as base58 `String`; validation rejects
   Optimized submissions. Pro: human-readable, easy to inspect.
   Con: Optimized-form submissions that are semantically
   identical get rejected; mismatch with the form
   admin-entrypoint mutations end up writing.

3. **Normalize before hashing.** Protocol parses the supplied
   storage against the v2 template's storage type via
   `Script_ir_translator.parse_data`, then re-unparses in a fixed
   form (likely Optimized) via `unparse_data`, then hashes the
   canonical bytes of the re-unparsed tree. Pro: both submission
   forms accepted; the address is independent of submission form.
   Con: off-chain address derivers need access to a Michelson
   typechecker, not just a hash function; adds gas cost to the
   address-consistency check at validate time.

4. **Hash the user's verbatim bytes.** Whatever bytes the user
   sent on the wire, with no normalization. Pro: minimal protocol
   surface. Con: two semantically equivalent submissions yield
   different addresses, which is a UX footgun and a re-derivation
   hazard for cross-chain deterministic deployment.

Pinned: **Option 1 — require Optimized form on the wire.** The
storage value submitted in `Init_account` must already be in
Optimized form (ground-type values as `Bytes`); validation
rejects Readable submissions. This keeps the address-consistency
check a pure hash (no typecheck / re-unparse on the validate
path) and matches the steady-state form admin-entrypoint
mutations end up writing. The burden falls on tooling: wallets
and off-chain address derivers must emit Optimized-form storage,
which they already have the machinery to do. The other three
options (Readable-only, normalize-before-hashing, verbatim)
remain documented above as the alternatives weighed against
this choice.

### Owner field — dropped; admin auth enforced by the protocol

v1's KeyRing storage is `Pair owner keys`, where `owner` is the
account's own address and admin entrypoints authorize by checking
`SENDER == owner`. The `owner` field exists only for admin
authorization — the `authenticate_manager` view never reads it.

Keeping `owner` in v2 is awkward: the account's address is
`tzx = H(template, initial_storage, salt)`, so if `owner` were
both part of `initial_storage` and required to equal `tzx`, the
constraint `owner == H(… ‖ owner ‖ …)` is a hash fixpoint with no
closed-form solution.

**Pinned: drop the `owner` field; the v2 template's storage is
just the `keys` list, and admin authorization moves to the
protocol.** The admin-entrypoint dispatch requires
`sender == destination` — i.e. the account is calling itself via
a self-Transaction. This gives exactly v1's guarantee (Bob
calling Alice's `%set_keys` has `sender = Bob ≠ destination =
Alice`, rejected; Alice calling herself is allowed), with no
stored `owner`, no fixpoint, and the address committing to
exactly the stored bytes (`H(template, keys_bytes, salt)`).

Consequences:
- v2 ships its own ownerless KeyRing template, so
  `KEY_RING_V2_HASH ≠ KEY_RING_V1_HASH` (see *Address
  derivation*).
- `apply.ml`'s admin dispatch gains a `sender == destination`
  check before routing to the entrypoint. Concretely: the
  immediate sender (the Transaction's source for an external
  Transaction, or the previous contract for an internal one) is
  required to equal the destination implicit address before
  routing to `apply_admin_entrypoint_at_implicit`. This applies
  uniformly to both tz1-5 and `tzx` accounts; the v1 template's
  in-script `SENDER == owner` check stays in place as defensive
  duplication for v1 accounts.
- Externally-administered accounts (one account managing
  another's keyring) are foreclosed — admin is strictly
  self-Transaction-only. v1 didn't support this either, so it is
  not a regression.

**Alternative considered:** keep `owner`, have the protocol
inject `owner = source` and hash only the keys list (so the user
need not solve the fixpoint). Rejected: it reuses v1's template
but leaves the address committing to the keys list rather than
the full stored storage, and keeps a redundant field whose value
is fully determined by the address. Dropping `owner` is simpler.

**Alternative considered:** drop `owner` but have the template
check `SENDER == SELF_ADDRESS` rather than relying on the
protocol. Rejected: `step_constants.self` is typed
`Contract_hash.t` and `SELF_ADDRESS` is hardwired to return an
*originated* (`KT1`) address (`script_interpreter.ml`'s
`ISelf_address` builds `Contract (Originated sc.self)`). An
implicit/`tzx` account cannot be represented there without
widening `self` across the typed IR and interpreter — a
protocol-environment-level change far larger than the
protocol-side `sender == destination` check.

### Op name

`Init_account { code_ref; initial_storage; salt }`. Neutral semantic
name — it signals that an account is being brought into being, not
that keys are being "revealed." (Nothing is being revealed in the
v1 sense; the account is being committed.)

Tag: **116** — the first available manager-op tag. Tags 107-115
are the existing manager ops (`Reveal` through
`Update_companion_key`); the v1 spec reserved 116-119 as a
gap-extension range, and 116 is the natural pick (also the slot
the PoC briefly occupied with `Tzx_reveal` before that was
removed). Tags 120-149 are likewise unused but conventionally
reserved for future blocks; the immediate successor to 115 is the
clean choice.

### Key selection for the Init_account signature

The signature on `Init_account` verifies against exactly one of
the keys committed in `initial_storage`. v2 reuses v1's two
envelope shapes (§3.7 of the v1 spec) to identify the signer:

- **Legacy single-signature envelope** — the key under the
  reserved name `"default"`
- **Named envelope** `(key_name, signature_bytes)` — the key under
  `key_name`

The named envelope's `signature_bytes` carries either a flat
signature (for Ed25519/Secp256k1/P-256/BLS/Mldsa44) or, for
passkey entries, the WebAuthn assertion triple
`(authenticatorData, clientDataJSON, sig)` — same shapes as v1.

**Note on the bootstrap path.** v1's auth gate verifies the named
envelope (in both its flat-signature and passkey sub-shapes) by
running the installed authenticator's Michelson view, whose
script and storage are resolved from `Storage.Authenticator`. For
`Init_account` the authenticator is being installed by this very
op, so the *storage-resolved* dispatch is not available at
verification time — but the keyring value is available, in the
op's `initial_storage`, and the verification machinery does not
otherwise depend on persistent storage. Two ways to verify:

1. **Run the supplied keyring through the same view machinery.**
   Drive a view execution with the template script (known from
   `code_ref`) and `initial_storage` (from the op) instead of the
   storage-resolved pair. The audited template performs the
   envelope dispatch and the WebAuthn checks exactly as it does
   for installed accounts — no logic duplication.
2. **Verify directly in OCaml.** Extract the named key from
   `initial_storage` (the existing `read_keyring_pk_from_authenticator`
   helper already parses keyring storage) and call the
   appropriate verifier. All verifiers are plain OCaml functions:
   `Operation.check_manager_op_signature` for flat schemes, and
   — importantly — `Signature.P256.verify_passkey`
   (`lib_crypto/p256.ml`, exported in the `.mli`, independently
   unit-tested) for the passkey sub-shape. Risk: this duplicates
   the template's verification logic, which must then be kept in
   sync.

**v2 supports passkey on the bootstrap path** — i.e.,
`Init_account` may be signed by a passkey key committed in
`initial_storage`. (Implementation status: the current
implementation rejects the passkey envelope on the bootstrap path
with `authenticator_contract.init_account_passkey_unsupported` and
a TODO pointing at Approach 1 below; flat-signature envelopes are
supported. Implementing Approach 1 is not a drop-in reuse of the
installed-account machinery: the Michelson `VIEW` opcode resolves
its target's script and storage *from the context*, so the
synthetic-viewer trick `check_via_view` uses cannot reach a
supplied storage. It needs a protocol-internal view-execution
helper — typecheck the template, locate the `authenticate_manager`
view's typed IR, and run it through `Script_interpreter` against
the supplied storage — i.e. `Script_ir_translator` / interpreter
surface, not just authenticator code. The fallback remains
Approach 2 (decode the packed passkey envelope protocol-side and
call `P256.verify_passkey` plus the challenge-binding checks in
OCaml), at the cost of duplicating the template's WebAuthn logic.
Deliberately parked, 2026-06-05.) The OC4 dependency in earlier framings of this
spec was wrong: the PoC's OC4 choice is Option A (a dedicated
`CHECK_PASSKEY` Michelson primitive), but that primitive is a
thin wrapper over `P256.verify_passkey`, which already lives in
`lib_crypto` and is callable from any OCaml context. Whichever
OC4 option ships, the OCaml-level verifier exists. Approach 1 is
preferable for avoiding logic duplication; the choice between the
two is an implementation detail, not a design gate.

## Open questions (TODO)

- **G3 (Tezos X).** What are the concrete protocol-level
  requirements for cross-VM accounts under Tezos X / Canonical
  Rollup? The v2 scheme decouples identity from signing algorithm,
  which is necessary for cross-VM naming, but it may not be
  sufficient. Possible additional pieces include address-space
  coordination with rollup nodes, special bootstrapping rules for
  cross-VM transfers, or constraints on how the L1 and rollups
  interpret a shared `tzx` address. This needs to be reconciled
  with whatever Tezos X / Canonical Rollup design ships.

- **Per-op gating.** v1 and v2 ship a single closed template, so
  authenticators can only do signature verification — they cannot
  inspect operation contents to gate authorization on op kind,
  destination, amount, etc. Whether that becomes a v2.x follow-up
  (additional closed templates registered as global constants) or
  strictly v3 (arbitrary user-defined Michelson) is out of scope
  here.
