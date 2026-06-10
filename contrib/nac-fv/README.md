# NAC (CRAC) formal-verification spikes

Deductive verification of the **Tezos X cross-runtime (NAC/CRAC) kernel
code** with [Creusot](https://github.com/creusot-rs/creusot) → Why3 → SMT
(Z3, Alt-Ergo, CVC5/CVC4). Same goal and method as the
[`../michelson-fv/`](../michelson-fv/) campaign on the MIR interpreter:
*deductive* verification of the real kernel logic — production code
**recopied** into small self-contained spike crates with audited patches, a
fidelity ledger per spike, **no admits, no `#[trusted]`** on the function
under test.

**Rendered specification & status (per-property proven contracts in
collapsible blocks):**
[`nac-creusot-spec.html`](./nac-creusot-spec.html) — a self-contained HTML
page, open it in a browser.

**Process rules** (dashboard-first, invariant capture, fidelity
discipline): [`METHODOLOGY.md`](./METHODOLOGY.md). The page's
[Design invariants](./nac-creusot-spec.html) section is where
proof-discovered, previously-unwritten kernel invariants are persisted.

**Code on GitLab:**
[`tezos/tezos@francoisthire/nac-fv` → `contrib/nac-fv/`](https://gitlab.com/tezos/tezos/-/tree/francoisthire/nac-fv/contrib/nac-fv)

> **Status — honest framing.** M0, the M1 value layer and the M2 journal
> core are done; the general nesting-composition lemma and the end-to-end
> atomicity model (M3) are not. What is verified is a faithful **model / patched
> copy** of the kernel functions at commit `968266fcd8` (this branch's
> base), not the shipping binary: amounts are `u128` where prod uses `U256`
> (identical on the protocol-relevant domain < 2¹⁰⁵), and `format!`-based
> string code is re-implemented as proven loops. Every delta is recorded in
> the spike's `SPIKE-FINDINGS.md` fidelity ledger. A 2026-06-10 fidelity
> audit double-checked statements-vs-spec-vs-prod and fixed the two gaps it
> found (one-sided parse contract; missing u64-cap wrapper layer).

---

## What is proven

| Spike | Property (spec § 4) | Result |
| --- | --- | --- |
| `nac-creusot-slot-spike` | **NAC-SLOT** — the `%collect_result` dispatch-slot machinery of `MichelsonJournal` (`michelson_journal.rs:309-348`): error cases as iffs, write-once top slot, untouched state on error, full frame conditions, plus a LIFO round-trip lemma derived purely from the contracts | Proved (5) ✔ |
| `nac-creusot-depth-gas-spike` | **NAC-DEPTH** — `check_crac_depth`: `Ok ⟺ depth ≤ 128` **and** the only reachable error is the catchable `BadRequest` (a regression to a 5xx-classified variant — the block-abort DoS class — fails a machine obligation). **NAC-GAS-1** — `gas::convert`: exact ×100 / floor ÷100 with overflow iff, `0 ≤ loss < 100` truncation bound (gas is never *minted*), exact E→T→E round-trip, monotonicity | Proved (5) ✔ |
| `nac-creusot-journal-spike` | **NAC-J1/J3/J4/J5** — the `MichelsonJournal` checkpoint/commit/revert machinery against a two-region A1 reference store: total contracts (the H-0189 `unwrap_or_default` fallback is *in* the contract, plus a wipe theorem pinning its blast radius), receipt migration with the H-0173 `failed`-immunity clause, prod's US-1 unit test promoted to a ∀-quantified theorem, **J-COMPOSE at arbitrary nesting depth** (`theorem_jcompose_frame_revert`, via the newly-written-down `frame_capital` invariant, discipline preconditions discharged by proof), and `theorem_multi_path_revert_gap` (snapshot-path constancy shown load-bearing, companion to H-0122). Spec discoveries: INV-J2 corrected (backtracked is distinct-not-sorted), caller discipline made explicit then proof-discharged | Proved (24) ✔ |
| `nac-creusot-alias-spike` | **NAC-ALIAS-G1..G6** — the alias system specified and proven **generically over N runtimes** (RFC-grounded: *Cross-runtime contract calls* § Accounts, *Generalised alias code*): ensure≡compute (H-0056 generalized), idempotence, injectivity, capture guard, round-trip, **transitive collapse for a third runtime** (the routing arm prod marks "unreachable in two runtime mode", proven before any third runtime exists), and chain canonicalization (≤ 1 derivation from the native through any hop sequence). Discovery: registry completeness is a correctness precondition (I-11) | Proved (12) ✔ |
| `nac-creusot-amount-spike` | **NAC-VAL-1..4** — proof-friendly `format_tez_amount` / `parse_tez_amount` (`headers.rs:160-247`) fully characterized against a logic denotation (two-sided: `Some ⟺ parseable`, value pinned), and the theorems: `theorem_mutez_roundtrip_exact` (`∀ m:u64. parse_to_mutez(format_from_mutez(m)) = Some(m)`, prod wrappers + u64 cap), `theorem_tez_roundtrip` (d ∈ {6,18}), and **`theorem_no_mint_to_mutez_exact`**: `⌊w/10¹²⌋ ≤ u64::MAX ⟹ parse_to_mutez(format_from_wei(w)) = Some(⌊w/10¹²⌋)` — the EVM→Michelson value crossing is **floor, never ceiling**: dust is destroyed, never minted. Core lemma: digit truncation **is** Euclidean division | Proved (64) ✔ |

Why these properties: each is the spec-level guard for a real bug class
found by the Tezos X battle-test campaign (gas-sentinel misclassification,
block-abort-on-user-input DoS, unbalanced-checkpoint wipe, cross-precision
value distortion). The mapping is § 5 of the rendered spec page.

## Verify one spike

```sh
cd nac-creusot-amount-spike
cargo creusot          # translates the Rust to Why3 and discharges all VCs
```

Success prints `Proved (N files) ✔` with no `✘`. Requires the same
toolchain setup as `../michelson-fv` (creusot-std redirected to the local
clone by `[patch.crates-io]` in `~/.cargo/config.toml`; provers via
why3find — see `why3find.json` in each spike).

### Verify everything

```sh
for d in nac-creusot-*-spike; do ( echo "== $d =="; cd "$d" && cargo creusot 2>&1 | tail -1 ); done
```

## How to read the spec

- **The properties and their status** — the rendered page
  [`nac-creusot-spec.html`](./nac-creusot-spec.html): per-property badges
  and the proven Pearlite contracts, verbatim, in collapsible blocks.
- **The machine-checked statements** — the `#[ensures]`/`#[requires]`
  contracts and `#[logic]` denotation definitions in each spike's
  `src/lib.rs`. They are the spec; the page mirrors them.
- **What each spike establishes, and at what fidelity** — its
  `SPIKE-FINDINGS.md` (results + model→prod delta ledger + solver-engineering
  lessons).

## Scope & caveats

- **Model vs binary.** Theorems hold on faithful recopies with audited,
  behaviour-equal patches (`?`→`match`, `last_mut`→index, `format!`→proven
  loops, error payloads dropped — the 4xx/5xx classification reads the
  variant, never the message). Closing the compiled link (U256 `extern_spec`
  model, differential twin-vs-prod tests, upstreaming the proof-friendly
  rewrites) is the remaining M1 engineering.
- **Trusted leaves.** The Seq/integer theories of creusot-std/Why3, and
  the rollup host's `store_copy/move/delete` semantics (`StorageV1`),
  modeled in the journal spike as a proven two-region reference store
  (assumption A1 = "the real host behaves like it"; no `#[trusted]` code).
- **Creusot-build notes** (this toolchain version): Pearlite `<==>` chains
  need parentheses; enum `derive(PartialEq)` pulls `DeepModel` (drop it —
  Pearlite `==` is logical); private fields can't appear in public
  contracts; quantifiers must be *index-natural* (`a[j] == b[j - off]`, not
  `a[off + j] == b[j]`) or E-matching never instantiates them; big error
  branches want explicit one-hop `proof_assert!` chains; bool-form lemma
  wrappers (`*_holds`) are the way to invoke lemmas from executable code.

## Roadmap

- **M0** (done): harness revalidated; NAC-SLOT proven (the planned exit
  criterion), plus NAC-DEPTH / NAC-GAS-1 ahead of schedule.
- **M1** (core done): the value layer above. Remaining: U256 model,
  differential tests, upstream proposal.
- **M2** (done): journal layer (NAC-J1..J5, J-COMPOSE at arbitrary
  nesting depth, NAC-ORIG, H-0189 / US-1 / multi-path-gap theorems) and
  the generic N-runtime alias layer (NAC-ALIAS-G1..G6). Remaining before
  M3: NAC-GAS-2 (gateway responder bound) and the G7 forwarder behavior.
- **M3** (go/no-go after M2): a two-toy-runtime kernel model reusing the
  real journal types, for the end-to-end caller-controlled atomicity and
  tez-conservation theorems (NAC-ATOM-1..4).
