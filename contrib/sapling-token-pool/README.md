# Sapling token-pool client example

This example generates shield, private-transfer and unshield proofs for the
FA1.2, FA2 and ticket reference pools under
`src/proto_alpha/lib_protocol/test/integration/michelson/contracts/`. It prints
JSON for inspection. The CLI never signs or injects a manager operation, sends
tez, grants an allowance or operator, or sends a spending/viewing key to an RPC.
All quantities are **integer token base units**, without tez/decimal scaling.
Pass amounts as decimal strings when calling the JavaScript module. Numeric
values are rejected because JavaScript may round them before validation.
The pinned native verifier limits the absolute public Sapling balance to
2,100,000,000,000,000 base units per transaction. Shield and unshield requests
above that limit fail before loading state or proving parameters. Split larger
public movements into smaller transactions. This limit applies to the public
balance; it does not establish the pinned SDK's supported private-note range.

The implementation starts from Raphaël Cauderlier's work in
[!7252](https://gitlab.com/tezos/tezos/-/merge_requests/7252). The reference pool
format has since changed: withdrawals bind **`PACK address`**, rather than the
tez wallet's packed key hash, into the Sapling binding signature. This example
uses the actual requested address when constructing that signature. It does
not override a validator, supply a dummy destination, or modify a signed proof.

## Native deposit-first regression

The protocol integration test `alpha: sapling (fa12_reentrant_deposit_first)`
uses an exact-transfer FA1.2 issuer with a one-shot callback. A mixed batch
deposits a fresh note and withdraws an older note. The issuer then reenters
the pool and spends the fresh note after the outer Sapling diff is persisted.
With one token initially reserved, the nested withdrawal succeeds only when
the outer deposit executes first.

The same test originates a type-correct withdrawal-first mutation. It checks
the issuer's precise insufficient-balance failure and rollback of the complete
Sapling diff, both contract storages and all participating token balances.
After a public donation supplies the missing token, the identical signed
proofs succeed. This control distinguishes insufficient liquidity from an
invalid fresh root or consumed nullifier. Receipt assertions check the three
actual transfers and their order. This regression covers that callback issuer;
it does not establish an arbitrary issuer's transfer policy or custody safety.

## Install and generate

Use Node.js 22 or newer. Dependencies and transitive integrity hashes are pinned
by `package-lock.json`:

```sh
cd contrib/sapling-token-pool
npm ci --ignore-scripts
npm test
node cli.cjs --help
```

Supply a Sapling mnemonic file for the pinned SDK's default `m/` derivation
(without a mnemonic passphrase). Spending existing notes requires the same key
derivation that created them; this example does not import Octez wallet aliases.
Also supply the standard
`sapling-spend.params` / `sapling-output.params` files in one directory. Their
published SHA-256 values are respectively
`8e48ffd23abb3a5fd9c5589204f32d9c31285a04b78096ba40a79b75677efc13` and
`2f0ebbcbb9bb0bcffe95a397e7eba89c29eb4dde6191c339db88570e3f3fb0e4`.
The pinned SDK includes its parameter manifest and provenance document.
The CLI supplies local paths explicitly; it does not download parameters.

```sh
node cli.cjs shield --variant fa2 --pool "$POOL" --amount 15 \
  --rpc "$RPC" --params-dir "$PARAMS" --mnemonic-file "$MNEMONIC_FILE" > shield.json

node cli.cjs transfer --variant fa2 --pool "$POOL" --amount 4 \
  --recipient "$PEER_SAPLING_ADDRESS" --rpc "$RPC" \
  --params-dir "$PARAMS" --mnemonic-file "$MNEMONIC_FILE" > private.json

node cli.cjs unshield --variant fa2 --pool "$POOL" --amount 3 \
  --recipient "$PUBLIC_RECIPIENT" --rpc "$RPC" \
  --params-dir "$PARAMS" --mnemonic-file "$MNEMONIC_FILE" > withdrawal.json
```

Shielding defaults to this key's Sapling payment address when `--recipient` is
omitted. Private transfers accept a peer Sapling address. Memo size is eight
UTF-8 bytes. A full public-state snapshot is reused for note selection, witnesses
and the root; retry construction if that root becomes too old or an input is
spent before submission. Note selection uses exact integers and skips spent and
zero-valued notes.

For an isolated mockup, replace `--rpc` with
`--octez-client octez-client --base-dir "$MOCKUP" --mode mockup`.
For offline construction, use `--diff-file snapshot.json --chain-id "$CHAIN_ID"`;
the snapshot must be the complete `single_sapling_get_diff` response, starting
at commitment/nullifier offset zero, for the configured pool and chain.

### Known limitations of this example

This is a construction example, not a wallet. Besides the scope stated above:

- Every command downloads the pool's complete Sapling state and rebuilds the
  commitment tree. This does not scale to a large pool.
- Note selection takes unspent notes in the order the viewer returns them
  until the amount is covered. It does not minimise the number of inputs or
  avoid linking notes.
- The pinned SDK builder uses one commitment randomness value for all outputs
  of a transaction, including the change output. The commitments still differ,
  but a wallet should draw fresh randomness for each output.
- Shield transactions are built without an outgoing viewing key, as in the
  pinned SDK. The sender cannot later decrypt the output they created; only
  the recipient's viewing key can.
- A proof is valid only while its root is among the 120 most recent roots the
  protocol keeps for the pool (`Sapling_storage.Roots.size` at the pinned
  protocol; at most one root is added per block in which the pool changes).
  This also applies to shield transactions, which spend no note. Construct the
  proof shortly before submitting it.

## Variant-specific submission boundary

| Variant | Generated pool parameter | Public asset movement |
| --- | --- | --- |
| FA1.2 | List of Sapling transaction bytes | A deposit requires the caller's allowance to the pool; the pool pulls from `SENDER`. |
| FA2 | List of Sapling transaction bytes | A deposit requires operator authorization for the pool's configured token ID. |
| Tickets: transfer/unshield | `Pair None transactions` | Existing held tickets can be redeemed to an implicit account, or a compatible contract entrypoint. |
| Tickets: shield | No standalone pool parameter | A real ticket of the fixed ticketer and complete contents must accompany the proofs through its ticketer/adapter. JSON bytes cannot mint or forge a ticket. |

Ticket shield output includes `testMinterParameter` solely for the repository's
test-only `sapling_ticket_minter.tz` fixture. For the authenticated direct FA2.1
export/import route, use the separate reference adapters described below;
`testMinterParameter` is not an issuer export parameter. Ticket implicit recipients are
supported by the pinned protocol. Named contract receivers such as
`KT1...%receive` must accept `ticket (pair nat (option bytes))` at that entrypoint.

The construction example accepts bare implicit or KT1 FA recipients. A suffix such as
`%receive` creates a distinct token-ledger key that the contract cannot normally
control as `SENDER`; both the generator and FA reference contracts reject it.
The contract's canonical 28-byte default-address guard depends on the pinned
protocol encoding and must be reviewed after protocol changes. Native smart-rollup
and enabled ZK-rollup addresses also have that default encoding length; the
example's recipient codec covers implicit and KT1 destinations. A bare KT1 FA
payout credits a token ledger; it does not execute recipient/DEX code.

Address serialization uses the validated `@taquito/utils` 22-byte destination
encoding plus the complete ticket-entrypoint suffix, packed as a Micheline bytes
node. This is canonical `PACK address`; it avoids the pinned Michelson codec's
tz4 omission and its truncation of additional `%` characters. The first `%`
separates the address from the entrypoint; the complete remaining name is
preserved, including a valid name such as `receive%part`. Named implicit ticket
recipients, empty/overlong entrypoints, `%default` and unpaired UTF-16 surrogates
are rejected. Valid Unicode names are not normalized. Unit tests cover tz1–tz5
destination tags. Recognizing/encoding tz5
does not establish that the destination chain enables its activation feature;
online tz5 withdrawals check `tz5_account_enable` in the selected block's
constants and refuse to prove unless it is explicitly true. Node-backed
snapshots resolve the selected block to a hash, then read constants and Sapling
state at that same hash. Local mockup exposes a single mutable context, so it
supports only `head` and requires exclusive access to its base directory while
generating. An offline `--diff-file` cannot establish feature activation and
therefore rejects tz5 withdrawals; use a node or isolated mockup source for
those. The example does not activate the feature or bypass protocol feature
gates, and a preflight check cannot guarantee a future operation's inclusion.

The FA2 variant can custody an FA2.1 asset through its ordinary FA2 `%transfer`
interface, subject to that issuer's transfer policy and operator/allowance
authorization. For example, the pinned protocol's CLST issuer forbids KT1
ledger holders, so it cannot back this pool through that route even with an
operator approval. ABI compatibility does not override issuer policy. This is
ledger custody, not ticket export/import. The ticket
variant uses the TZIP-26 ticket payload type; its generic pool interface is
unchanged. Its test minter is not an FA2.1 issuer. The new ingress and egress
adapters supply the standard wrapping and immutable recipient route for direct
ticket export/import. The signed pool recipient alone does not authenticate
additional unsigned adapter arguments. One ticket pool
fixes both ticketer and the entire contents, including optional bytes; exports
with different contents are different assets for this pool. See
[TZIP-26](https://gitlab.com/tezos/tzip/-/blob/f0acad1b8215e3e07c879546c186488a0aa86963/proposals/tzip-26/tzip-26.md).

## FA2.1 ticket construction

The reference [ingress](../../src/proto_alpha/lib_protocol/test/integration/michelson/contracts/sapling_fa21_ingress.tz)
and [egress](../../src/proto_alpha/lib_protocol/test/integration/michelson/contracts/sapling_fa21_egress.tz)
implement a bounded direct-export route. They have no admin entrypoint or
mutable routing. They are not a universal bridge for arbitrary issuer policies.
The native CLST test profile fixes ticket contents to `Pair 0 None`; CLST ledger
recipients must be default implicit addresses. Other compatible issuers still
require checking their actual export/import ABI, transfer policy and contents.

The following are construction templates; the CLI still generates JSON only.
Review origination and manager operations separately with the chosen wallet.
First originate the ticket pool with its fixed identity:

```michelson
Pair {} None (Pair "<ISSUER>" (Pair 0 None))
```

Generate a 15-unit shield proof for that pool:

```sh
node cli.cjs shield --variant ticket --pool "$POOL" --amount 15 \
  --rpc "$RPC" --params-dir "$PARAMS" --mnemonic-file "$MNEMONIC_FILE" > shield.json
```

Originate a fresh ingress using the `transaction` hex field from `shield.json`
as `<PROOF>` (without another PACK wrapper):

```michelson
Pair "<POOL>" (Pair "<ISSUER>" (Pair 0 None)) 0x<PROOF> False
```

The owner calls the issuer's `%export_ticket` with zero tez and this parameter:

```michelson
{ Pair None { Pair "<INGRESS>" { Pair "<OWNER>" 0 15 } } }
```

The issuer authorizes the owner/operator and sends a real ticket to the ingress.
No standing adapter allowance is needed. Ingress checks issuer sender, complete
ticket identity and zero tez, marks itself used, then forwards the real ticket
and stored proof to the pool. Failure rolls the flag back with the export.
A successful ingress cannot be used again. A new proof needs a new ingress.

An unused ingress also expires. Its stored shield proof names a Sapling root,
and the pool accepts a proof only while that root is among its 120 most recent
roots (at most one root is added per block in which the pool changes). The
check applies even though a shield spends no note. Once the root leaves that
window the pool rejects the proof, the export rolls back, and no asset moves.
Because the ingress has no update path, it can then never succeed: originate
a new ingress with a fresh proof. Originate an ingress shortly before the
export, and do not treat one as a long-lived deposit address.

Originate the reusable egress with its fixed final ledger beneficiary:

```michelson
Pair "<POOL>" (Pair "<ISSUER>" (Pair 0 None)) "<BENEFICIARY>"
```

Check its code and immutable storage before using its address as a recipient.
Then generate the withdrawal **to the egress address**:

```sh
node cli.cjs unshield --variant ticket --pool "$POOL" --amount 15 \
  --recipient "$EGRESS" --rpc "$RPC" \
  --params-dir "$PARAMS" --mnemonic-file "$MNEMONIC_FILE" > redemption.json
```

The resulting `poolParameter` is submitted to the pool with zero tez. The proof
binds the egress address, which binds its immutable issuer, pool, identity and
beneficiary; relayers supply no beneficiary argument. Egress checks the pool
sender, asset and default beneficiary encoding, then sends the ticket to
issuer `%import_ticket` as `{ Pair beneficiary { ticket } }`. The JSON client
does not forge or serialize a ticket value. A policy failure rolls the withdrawal
back. An immutable invalid route cannot be repaired in place: choosing another
egress requires a newly signed recipient proof.

Review `publicBalance`, `boundData`, `recipient` and `poolParameter` before
arranging an operation. Any FA pool call must attach zero tez. The pool fixes
one underlying token identity; the proof does not make an arbitrary token
implementation honest. Public boundary amounts, recipients, payer, asset and
timing remain visible.

## Reproducible real-proof mockup tests

```sh
OCTEZ_CLIENT=octez-client SAPLING_PARAMS_DIR="$PARAMS" npm run test:mockup
OCTEZ_CLIENT=octez-client npm run test:packing
OCTEZ_CLIENT=octez-client SAPLING_PARAMS_DIR="$PARAMS" npm run test:tz5
OCTEZ_CLIENT=octez-client SAPLING_PARAMS_DIR="$PARAMS" npm run test:fa21
OCTEZ_CLIENT=octez-client SAPLING_PARAMS_DIR="$PARAMS" npm run test:fa21:tz5
```

`test:mockup` creates an isolated mockup under ignored `.local/`, uses public
bootstrap manager keys and a public test Sapling mnemonic, originates the actual
reference/token fixtures, constructs proofs with the **published pinned npm
packages**, and applies local operations. It covers all three variants, named
ticket delivery including an actual `receive%part` receiver copied into the
isolated test directory, default-KT1 FA ledger payout, FA2 private transfer while the
underlying token is paused, and exact deposit-first mixed-batch ordering. It also
revokes the FA1.2 allowance, requires the exact external `NotEnoughAllowance`
failure during simulation, checks the Sapling diff and three token balances are
unchanged, renews the allowance and successfully retries the identical proofs.
This tests simulation rejection and its successful retry; it does not inject an
intentionally failing manager operation. The harness also
checks that an intermediate Sapling root created in one call cannot immediately
be spent by a later proof in that same call, with a persisted-root positive
control. Set `KEEP_MOCKUP=1` to retain local artifacts.
For a focused rerun, set `SAPLING_TEST_VARIANTS=fa1.2`, `fa2`, or `ticket`
(a comma-separated list is also accepted).
`test:packing` separately compares generated tz1–tz5, default KT1 and named ticket
KT1 bytes, including `receive%part`, with the selected native client's `hash data ... of type address`,
using an explicitly enabled tz5 context. A second context disables the flag and
requires the specific tz5 parser failure, with a tz1 positive control.
Separate native-only controls check default and named smart-rollup/ZK-rollup
address framing and the specific disabled-ZK-rollup parser error, with a
smart-rollup positive control. They validate the length guard across the
protocol's destination cases and make no rollup token-custody or receiver claim.
`test:tz5` generates a real ML-DSA44 destination key in its isolated mockup and
applies actual shield/unshield proofs for all three pools. It checks exact signed
address bytes, FA ledger payouts or implicit ticket balance, and emptied public
reserves. The outer manager source remains the public bootstrap key; this test
does not establish ML-DSA44 manager signing, recipient spending, mainnet feature
activation, or post-quantum Sapling security. All native test commands explicitly
select the caller's linked Alpha protocol. Older clients without tz5 support
cannot run the expanded packing/tz5 matrices.

`test:fa21` enables native contracts only in its new local mockup, deposits real
CLST, and runs SDK-generated proofs through actual export/ingress/shield and
unshield/egress/import. It checks source and beneficiary balances, exported
ticket balances, unchanged total supply, immutable routing and the one-shot
flag. Its underpayment/replay failures are rejected during simulation. The
OCaml `clst_fa21_ticket_adapter_roundtrip` regression separately finalizes failed
manager operations and checks persisted Sapling, ticket, ledger, storage and
supply rollback, including an actual CLST import-policy failure. Neither test
activates a feature on a live network or establishes every FA2.1 issuer policy.

`test:fa21:tz5` runs the same real CLST export/shield/unshield/import path with
an ML-DSA44 key's tz5 address as the immutable final beneficiary. It explicitly
enables both local features, checks the exact beneficiary configuration and
15-unit native ledger credit, and requires a separate disabled context to
reject origination of that actual egress storage with `Tz5_account_disabled`
before proving. The proof signs the egress KT1 address; the generator's direct
tz5-recipient preflight does not inspect a KT1 receiver's stored beneficiary.
This combined case does not establish tz5 manager signing or recipient spending.

A freshly created note cannot be spent by a later proof in the same batch
before its root is persisted. The native callback regression described above
checks the distinct later-call case and the resulting deposit-first dependency.
These tests do not establish cryptographic soundness, production readiness,
arbitrary token behavior, every ticket receiver, or a source-to-proof theorem.

The lower-level builder/forger modules are distributed by `@taquito/sapling`
25.1.1 but are not its stable top-level wallet API. Its emitted CommonJS builder
incorrectly reads `blakejs.default`; the root bundle handles that interop but
does not export the builder. `vendor/sapling-transactions-builder.cjs` therefore
contains the exact published builder with only that CommonJS import correction
and relocated sibling module paths. Its full Apache-2.0 license and upstream
notice are retained in `vendor/`. Keys/viewing use the supported root bundle;
the low-level loader is configured explicitly with verified parameter hashes.

`tools/vendor-builder.cjs` checks upstream artifact SHA-256
`280993b18e876e8696d91224516c96212bf3dedf564cc2c9eb2874e0bd0e8ec9`
and regenerates the local adapter. A unit test requires the adapter to equal
those exact transformations; no proving, signing, ciphertext, or validator
logic is changed. Source provenance is the published
[`@taquito/sapling` 25.1.1 package](https://www.npmjs.com/package/@taquito/sapling/v/25.1.1)
and its [upstream repository](https://github.com/ecadlabs/taquito).
Dependency upgrades require reviewing this adapter and rerunning real-proof
tests. This permits honest address-bound construction while the existing
top-level wallet method still implements tez/key-hash withdrawals.
