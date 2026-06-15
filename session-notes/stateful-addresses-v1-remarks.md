# SA-V1 design remarks

Companion notes to `stateful-addresses-v1-draft.md`. Captures discussion that informed the design but doesn't need to live in the design doc itself.

## 1. The mempool re-derives `op_digest`

`op_digest` is not stored anywhere on chain — it's a function of (op, chain context, account state). Every validator (mempool node, baker assembling a block, full node re-validating an inbound block) re-derives it per op. The inputs are all locally available; the cost is a few cheap context reads plus one Blake2b.

### Where each input comes from at validation time

| Field | Source |
|---|---|
| `"TZX_AUTH_V1"` | Protocol-constant OCaml literal. |
| `chain_id` | Chain *context* — the validator already knows which chain it's on. The threaded `Raw_context.t` carries `Chain_id.t` (see `raw_context.mli`). **Not** in the op or the shell header. |
| `account_address` | `op.source`, from the parsed manager-op contents. |
| `template_tag` | Account state, looked up from `Storage.Contract.Authenticator_contract.find ctxt source` (the new SA-V1 storage namespace). On miss, the lazy-install path projects from `Manager`. Constant `KEY_RING_V1` in v1 once resolved. |
| `counter` | `op.counter`, from the parsed contents. The expected counter for the validity check is read separately from `Storage.Contract.Counter.find ctxt source`. |
| `canonical_bytes(op_or_batch)` | The op contents, encoded via `Operation_repr.encoding` — either re-serialized at digest time or carried as wire bytes through validation. |

## 2. Shell vs protocol: who has access to what

A clean separation question came up: the shell-side mempool sees protocol-specific operation contents as *opaque bytes* (the `proto` field of `Operation.t`). So how is `op_digest` rebuilt?

**Answer**: the rebuild happens at the *protocol validation* layer, not the shell-mempool layer. The mempool's contract with the protocol is unchanged from today.

**Call flow.**

1. Mempool receives an operation as `Operation.t` with opaque `proto` bytes.
2. Mempool calls the protocol's validation entrypoint:
   `Validate.validate_operation : Raw_context.t -> ... -> Operation.t -> ...`
   (declared in `src/proto_alpha/lib_protocol/validate.mli`).
3. Inside `validate_operation`, the protocol decodes `op.proto` via `Operation_repr.encoding` into a typed OCaml value. Every field (source, counter, contents) becomes a regular OCaml field access.
4. Protocol computes `op_digest` using parsed fields + `Raw_context.t` lookups + protocol constants.
5. Protocol resolves the authenticator (lookup, possibly lazy install).
6. Protocol invokes `%authorize` with `(op_digest, witness)` under `auth_gas_cap`.
7. Returns valid/invalid to the mempool, which decides to include or drop.

**Same pattern as today's manager-op validation.** Today's signature check follows the same flow: shell delegates to protocol; protocol decodes the op, reads `Manager[source]` to get the revealed pk, reads `Counter[source]` to check the counter, verifies the legacy signature against `\x03 ‖ canonical_bytes(op)`. The shell never parses manager-op contents in either case.

**The only new storage read inside the protocol** is `Authenticator_contract.find` (one extra context lookup vs. legacy validation).

## 3. `chain_id` vs `branch`

Today's manager-op signing payload doesn't bind `chain_id`. The legacy watermark for generic operations is just `\x03` — no chain_id. Cross-chain replay protection on legacy ops comes via the `branch` field (a recent block hash, in the shell header) — block hashes don't collide across forks, so a signature tied to a specific block is implicitly tied to a specific chain.

This is a *freshness mechanism*, not a clean chain identifier. SA-V1's explicit `chain_id` binding is *stronger* cross-chain protection than the legacy envelope — it doesn't depend on `branch` happening to identify the chain, just on the chain context.

EIP-7702 hit exactly this issue in Ethereum's discussion of cross-chain `delegated_authorization`: explicit chain-id binding turned out to be necessary even when other replay vectors looked closed.

## 4. Why not put context fields into the op header?

A natural-looking simplification: bake `chain_id` (and maybe `template_tag`) directly into the manager-op header, so the digest is "just the op". Three reasons not to:

1. **Bloat.** `chain_id` is 32 bytes per op, redundant for every recipient (every node already knows which chain it's on). Multiplied across all manager ops ever, this is meaningful waste. The validator-side cost it would save (a context lookup) is essentially free.

2. **Layer mixing.** `chain_id` is a property of the *chain context*, not of the *operation*. Embedding it conflates layers. Today's op encoding is clean — protocol-redundant fields stay out. Changes to add chain_id propagate to *every* op type (consensus, manager, …), not just SA-related ones.

3. **`template_tag` is qualitatively different.** It's per-account state, so the protocol must read the account regardless of what the op claims. Letting the wallet declare a tag in the op header would only enable a *cross-check* (reject if the wallet's claimed template ≠ the installed one). In v1 there's only one template, so the check is vacuous; in v2 it might be useful but it's additive — doesn't have to land in the v1 header.

**Bottom line.** The "compute digest from op + protocol context" pattern is standard (it's also how Ethereum's signed-tx hash works after EIP-155: chain id comes from the signer's notion of the chain, not from on-wire bytes). The mempool's "re-derive" cost is cheap; embedding context into the op encoding pays a permanent bandwidth/storage tax for no real win.

## 5. Global constants table vs contracts cache

Two mechanisms in Tezos that look superficially similar but serve different purposes. Worth being explicit about the distinction since SA-V1 picks one specifically.

**Global constants table.** *Persistent on-chain storage* for shared Micheline expressions. Content-addressed: the key is the Blake2b hash of the canonical encoding. Designed for *code deduplication across contracts* — if many contracts share a library, register it once, reference it via `(constant "<hash>")` in each contract's code. Introduced in Hangzhou (Dec 2021). Lives in protocol storage; entries persist forever; whoever registers pays storage burn (in our case: no one — the protocol registers `KEY_RING_V1_HASH` itself at activation).

**Contracts cache.** *In-memory cache* that holds parsed/typechecked contract scripts so subsequent invocations don't re-parse them from storage. An *execution-speed* optimization, not a storage one. Lives in the validator's process memory, has a bounded size, evicts under pressure, rebuilt cold on node restart. On a cache miss, the protocol reads the contract from storage and parses it; the cache then re-populates.

**Different axes.** Global constants reduces per-account *storage cost* (50 B reference vs ~4 KiB inline). The contracts cache reduces *parse-and-typecheck cost per execution*. They're independent — and in fact compose: the same Michelson code can live in the global constants table *and* be cached as a parsed `Script_repr.t` after first execution. SA-V1 benefits from both: storage dedup via the constants table, plus warm-cache execution (every stateful account runs the same code, so a single cache slot accelerates all of them).

## 6. Where the bytes live: storage representation options

Given that the cache is orthogonal (§5), the live design question for SA-V1 is the *storage representation* of the KeyRing template body. Three serious candidates:

| Where the KeyRing bytes live | Per-account storage | Forward path to v2 templates |
|---|---|---|
| **(A) Global constants table** *(current design)* | ~50 B (the `(constant "<hash>")` reference) | v2 templates land as additional global-constant entries; uniform mechanism. |
| **(B) Inline in each account** | ~4 KiB | Same as A but wasteful. |
| **(C) Protocol-baked code, no on-chain code field** | 0 B (no code field) | Loses the "authenticator is a Michelson contract" abstraction; v2 (multiple templates) needs tag-dispatch in protocol code rather than a normal contract reference. |

**Why A over C, given C saves the 50 B per account?**

1. **Abstraction integrity.** Under A, "the authenticator is a Michelson contract" is true uniformly: an `Authenticator_contract[address]` storage value points to code (via the constant) and storage (the ring). Under C, the protocol has a special-case "if account is stateful, route to hardcoded routine" path that bypasses normal contract-execution mechanics. The design's auth-mode/call-mode framing, the `/run_view` reuse, and the path through the validity-phase auth gate all assume A's model.

2. **Forward path to v2.** When a v2 template ships (KEY_RING_V2 with weights, say), under A it lands as another global-constant registration; the protocol just needs `template_tag` dispatch on which constant hash to install at admin-entrypoint time. Under C, every template is a hardcoded protocol routine, with switching logic in the runtime — heavier and harder to extend.

3. **Reuses production-tested mechanism.** Hangzhou's global-constants has 4+ years on mainnet; the embedding pattern (binary as hex literal in `lib_protocol/`, regen command + regression test) is already established by CPMM / liquidity-baking and reused on this branch by `authenticator_template.ml`. C would be net-new protocol machinery for SA-specific code routing.

4. **Cost asymmetry.** 50 B per stateful account is small. At a hypothetical 10M stateful accounts, that's 500 MB of redundant references — meaningful but not enormous, and dwarfed by per-account storage already (counter, balance, ring entries themselves).

**Bottom line.** A is right for the storage-representation question; the contracts cache stacks on top regardless. The two mechanisms aren't alternatives.

## 7. `version_latch` — what it actually buys

This came up twice during review, so worth pinning down.

**Setup recap.** Each stateful account has a `version_latch : bool` that starts `false` and flips `true` on the first `%add_key` that takes |ring| to 2. While `false`, both legacy and named envelopes are accepted; while `true`, only named envelopes are accepted (`Encoding_version_downgrade` for legacy). The flip is one-way, even if the ring later shrinks back to size 1.

**One clarification first.** SA-V1 uses tz1/2/3/4/5 (implicit) addresses; not KT1. The `Authenticator_contract[address]` is an internal protocol-storage entry, not an originated contract with its own pkh-independent address. The implicit address never changes; only the storage at that address gains an authenticator entry on first use.

**When the entry is created.** Three scenarios, all with the same initial state:

- *Existing account, already revealed* (`Manager[pkh] = Public_key pk`): on the first post-activation manager op, lazy install writes `Authenticator_contract[address] = KeyRing({"default": pk})` and atomically deletes `Manager[pkh]`. Ring = {default → pk}, |ring| = 1, latch = `false`.
- *Existing account, unrevealed* (`Manager[pkh] = None | Hash _`): the first op must still be Reveal; the Reveal directly installs `Authenticator_contract[address] = KeyRing({"default": pk})` from the revealed `pk`. Ring = {default → pk}, |ring| = 1, latch = `false`.
- *Brand-new post-activation account*: same as the unrevealed case. Ring = {default → pk}, |ring| = 1, latch = `false`.

So at *creation*, the latch is always `false`. It only flips later, on the first `%add_key`.

**Originally cited rationale (D6).** "A latch (vs a dynamic `if |ring| ≥ 2` check) closes a replay window where an attacker could add a key, sign legacy, then remove the key."

This framing is shakier than it sounds. The counter binding in `op_digest` already advances on every admin op, so any pre-signed legacy envelope from before an `%add_key`/`%remove_key` cycle is counter-stale and dead. The literal replay scenario the rationale gestures at is mostly closed by the counter alone.

**More grounded rationale (envelope contract stability).** The real value is downstream: for wallets, signers, indexers, explorers. Without the latch, "is the legacy envelope acceptable for this account?" becomes a *dynamic* question of current ring size:

- Wallets must re-check on every op.
- Hardware signers / HSMs that only know the legacy envelope and don't track ring history can produce ops that the protocol rejects.
- Indexers infer different envelope semantics for the same address at different times.

With the latch, the answer is *monotonic*: once an account has ever been multi-key, named envelope forever. The ecosystem's mental model stays simple. Reverting from `|ring|=2` back to `|ring|=1` is rare in practice (requires deliberately removing a key), but we don't want to expose downstream code to oscillating envelope semantics on the rare occasion it happens.

**Bottom line.** D6 is still right. The better way to state its rationale is "monotonic envelope contract for the ecosystem" rather than "closes a replay window". The counter already closes the literal replay vector; the latch closes a UX/integration cliff.
