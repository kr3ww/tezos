# ERC-20 as a Michelson contract, exposed to EVM

**Status:** scaffold (draft). Depends on !21715 (`callMichelsonView`) and
!21730 (`deriveAliasBytes` / `deriveAliasString`) being merged. Once
the design stabilizes this should move to its own repository.

## Architecture

```
                EVM interface                     │   Michelson interface
                                                  │
   user EOA ──► ERC20Wrapper.sol  ──► CRAC ───────┼──►  erc20.tz (compiled
                                       gateway    │       from erc20.mligo)
                  │                               │       │
                  │                               │       ▼
                  │                               │     storage:
                  │                               │       balances: bigmap
                  │                               │       allowances: bigmap
                  │                               │       total_supply
                  │                               │       admin = wrapperKT1
                  ▼                               │
              Transfer/Approval                   │
              events (atomic w/ CRAC)             │
```

- All ERC-20 state lives **on the Michelson side**: balances, allowances,
  total supply. Single source of truth.
- The EVM wrapper is a thin adapter (~250 LOC). It has no internal state.
  Its only job: authenticate `msg.sender`, derive aliases, encode args
  via tx-codec, call the Michelson contract through CRAC, and emit
  ERC-20-compatible events on success.
- Trust model: the Michelson contract restricts mutating entrypoints to
  `SENDER == admin`, where `admin = deriveAlias(wrapperEVMAddress)`. The
  wrapper is therefore the only caller; it is responsible for correctly
  passing the user's identity (derived from EVM `msg.sender`) as an
  explicit `from_` parameter.

## What this gives us that an FA2.1 wrapper does not

ERC-20 has amount-based allowances (`approve(spender, X)` /
`transferFrom`). FA2 / FA2.1 deliberately chose an operator model
(`(owner, operator) → bool`) — it dodges the classic ERC-20 approve
race and composes better with multi-asset transfers, but it does not
match what EVM-side ERC-20 consumers expect.

By writing the Michelson contract with native ERC-20 semantics, the
EVM-facing surface is bit-exact ERC-20 — DEXes, indexers, wallets all
work without adaptation.

## Files

- `erc20.mligo` — CameLIGO source for the Michelson contract.
  Entrypoints: `transfer`, `transfer_from`, `approve`, `mint`, `burn`.
  Views: `balance_of`, `allowance`, `total_supply`, `token_metadata`.
  All mutating entrypoints are admin-gated (`SENDER == admin`).

- `ERC20Wrapper.sol` — Solidity wrapper. Exposes the standard
  ERC-20 ABI. Uses `deriveAliasString` (from !21730) to translate EVM
  addresses to KT1 aliases, `callMichelson` (existing) for writes, and
  `callMichelsonView` (from !21715) for reads.

## Roadmap (this MR is just the scaffold)

- [x] CameLIGO scaffold for the Michelson side
- [x] Solidity wrapper scaffold for the EVM side
- [ ] Compile `erc20.mligo` → Michelson and pin the script
- [ ] Wire tx-codec for argument encoding (currently TODO stubs)
- [ ] Wire `callMichelsonView` decoding for the read path
- [ ] Foundry integration tests against a mock CRAC gateway
- [ ] Live testnet deployment + end-to-end validation

## Formal verification plan (sketch)

The point of doing the ERC-20 in Michelson is to **get formal
verification of the token's invariants**. The plan stitches together
guarantees from each layer:

```
┌───────────────────────────────────────────────────────────┐
│  Layer 4: Composition / refinement theorem                │
│  "EVM-side ERC-20 call ≡ direct Michelson-side call"      │
├───────────────────────────────────────────────────────────┤
│  Layer 3: Wrapper correctness                             │
│  Solidity is stateless adapter. SMT-prove the encoding    │
│  branch + auth path (Halmos / hevm).                      │
├───────────────────────────────────────────────────────────┤
│  Layer 2: tx-codec correctness                            │
│  Encoding from Solidity types to Micheline matches the    │
│  canonical Michelson packing.                             │
├───────────────────────────────────────────────────────────┤
│  Layer 1: Michelson contract invariants                   │
│  Σ balances == total_supply, allowance non-negative, no   │
│  unauthorized state mutation. Verified with K-Michelson   │
│  / Mi-Cho-Coq / direct Coq spec.                          │
└───────────────────────────────────────────────────────────┘
```

Layer 1 is where the FV "alpha" is: a Michelson ERC-20 with proven
invariants is something EVM-native ERC-20 cannot offer. Layers 2-4
are unavoidable plumbing — they don't add safety, they prevent the
plumbing itself from breaking the layer-1 guarantees.
