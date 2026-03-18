# Bug Bounty Scope — Octez / Tezos

This file defines what constitutes a **valid, in-scope vulnerability** for the Tezos bug bounty program. AI agents auditing this codebase MUST apply these criteria before reporting a finding, to avoid false alarms.

---

## TL;DR for agents

Before flagging anything as a vulnerability:

1. **Is the bug in a live production protocol?** If it only exists in `proto_alpha`, it is NOT in scope.
2. **Is it already fixed in master?** If yes, it is NOT in scope.
3. **Does it affect a release branch?** If it only exists on development branches, it is NOT in scope.
4. **Is it a real security impact?** Logic errors that have no exploitable consequence are NOT in scope.

---

## Protocol liveness — the most important filter

The Tezos repository contains protocol code for **multiple protocol versions** at once:

| Directory pattern | Status | Bug bounty eligible? |
|---|---|---|
| `src/proto_alpha/` | **Development / unreleased** — proto_alpha is the next protocol being drafted. It is NOT deployed on mainnet. | **NO** — unless the same bug is confirmed in a live protocol |
| The 1–2 highest-numbered `src/proto_NNN_*/` directories (excluding alpha) | **Live** — the most recently activated protocol(s) running on mainnet/shadownet | **YES** |
| Older `src/proto_NNN_*/` directories | **Frozen** — old protocol snapshots, no longer active on any live network | **NO** |

### How to check if a bug is in a live protocol

When you find a suspicious code pattern in `proto_alpha`:

1. Identify the highest-numbered `src/proto_NNN_*/` directories (excluding `proto_alpha`) — these are the live protocols. Typically the top 1–2 by number are active on mainnet or shadownet.
2. Locate the equivalent code in those directories under `lib_protocol/` (it may have been refactored into a different file).
3. Check if the **same vulnerable logic** exists in those files.
4. If the bug is absent from all live protocol directories → **NOT in scope** (it was never shipped or has already been fixed).
5. If the bug exists in a live protocol directory → **potentially in scope**, proceed with full analysis.

**Proto_alpha is a sandbox.** Bugs introduced there during development are normal and expected — they will be caught during the review/governance process before activation. Do not report proto_alpha-only bugs.

---

## Release branch check

In addition to protocol directories, check Git branches:

- **`master`** — development trunk; may contain unreleased fixes
- **`tezos/latest-release`** — always points to the current stable release; use this as the ground truth for what is shipped

A bug is in scope only if it is present on **`tezos/latest-release`**. If it has been fixed in master but not yet released, that may still be in scope — flag it but note the fix status.

If the bug exists only on `master` and not on `tezos/latest-release`, it has not been shipped and is NOT in scope.

---

## Non-protocol code — different rules

Vulnerabilities outside the protocol layer (`src/lib_*/`, `src/bin_*/`, `src/kernel_*/`, `etherlink/`, tooling) follow different rules:

- **Shell, networking, RPC, storage**: Can be in scope regardless of protocol version, as long as the vulnerable code is present in shipped Octez binaries.
- **Baker / accuser / client**: In scope if present in released versions.
- **Dev tooling only** (`devtools/`, `scripts/`, CI configurations): Generally NOT in scope unless they introduce a supply-chain risk.
- **Smart rollup kernels** (`src/kernel_sdk/`, `etherlink/`): Can be in scope — check with the program maintainers.

---

## What counts as a real security vulnerability

A finding must have **concrete security impact** to be in scope:

| Category | In scope? | Notes |
|---|---|---|
| Funds at risk (theft, freezing, inflation) | YES | Highest priority |
| Network liveness (DoS, consensus stall) | YES | Must affect mainnet nodes |
| Ledger integrity (invalid state accepted) | YES | — |
| Cryptographic weaknesses | YES | If exploitable |
| Privilege escalation (RPC, admin endpoints) | YES | — |
| Logic errors with no exploitable impact | NO | Not every bug is a vulnerability |
| Missing input validation (no attack path) | NO | Describe the actual attack |
| Theoretical issues requiring physical access | NO | Out of threat model |
| Gas/fee miscalculations benefiting users | Case-by-case | Check program terms |
| Denial of service requiring baker rights | LOW priority | Note the required rights |

---

## Duplicate check

Before reporting, check:
1. Open GitLab issues at `https://gitlab.com/tezos/tezos/-/issues` — search for relevant keywords
2. The `CHANGES.rst` file — security fixes are noted there
3. Recent commits touching the affected file — the bug may already be fixed

---

## Summary checklist for agents

Before submitting a finding, confirm ALL of the following:

- [ ] At least one applies: the vulnerable code exists in a live protocol directory (highest-numbered `proto_NNN_*/`) **or** in non-protocol shipped code (shell, baker, client, rollup)
- [ ] The bug is present on `tezos/latest-release`
- [ ] The bug is NOT already fixed in master (check recent commits to the file)
- [ ] There is a concrete, exploitable attack path — not just a code smell
- [ ] It has not been previously reported (check GitLab issues and CHANGES.rst)

If any box is unchecked, **do not report it as a bug bounty finding**. You may still note it as a code quality issue in a separate channel.

**When in doubt**, report — but clearly state which checklist items you could not verify and why.
