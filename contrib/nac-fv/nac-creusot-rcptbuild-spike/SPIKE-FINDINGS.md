# Spike — NAC RCPT-VAL: ∀-theorems on the receipt builders

**Status: GREEN** — `Proved (13 files) ✔` (cargo creusot, no `✘`, no admits,
no `#[trusted]`).

Closes the NAC-RCPT-VAL residue: the receipt-value conventions were
review-grounded; this spike proves them as ∀-theorems on a faithful model of
the receipt builders' ASSEMBLY. All prod citations are
`etherlink/kernel_latest/tezosx-tezos-runtime/src/lib.rs` at commit
`92c762837e`.

## Theorems

| Theorem | Meaning |
|---|---|
| `theorem_rb_layout` | ∀ inputs, the success receipt's internal-op list is EXACTLY `[event?] ++ pre_transfer ++ [main_transfer(amount)] ++ rest` — lengths and positions: event at index 0 when present, every `pre` element at `evix + i`, main transfer at `evix + |pre|`, every `rest` element at `evix + |pre| + 1 + i`. |
| `theorem_rb_amount_convention` | ∀ inputs, regardless of the internals, the main-transfer slot carries exactly the crossing's input amount (class-(i): first-crossing value, never an aggregate) — and the TOP-LEVEL header amount is **0** (see deviations). |
| `theorem_rb_header_label` | The anti-promise, pointwise: two receipts with equal internal lists have equal durable deltas whatever their top-level amount headers/statuses — the header field is not an input to reconciliation. |
| `theorem_rb_durable_independence` | ∀ inputs, `durable_delta(success receipt) == amount + durable_delta(pre) + durable_delta(rest)` where `durable_delta` sums APPLIED transfer legs only — reconciliation comes entirely from the legs; the header (which is 0) never enters the sum. |
| `theorem_rb_failed_backtracks` | ∀ inputs, the failed builder's OWN contributions are durable-inert: the event is BackTracked, the main transfer Failed (RFC Example 4 shape), so `durable_delta(failed receipt) == durable_delta(pre) + durable_delta(rest)` — the `amount` argument is ABSENT from the sum (recorded on the Failed leg for indexers only). Corollary in the ensures: caller-passed internals with no applied transfer leg ⇒ delta 0. |

Statuses modeled as the enum `Stat { Applied, Failed, BackTracked, Skipped }`
(prod `ContentResult`); only `Transfer(_, Applied)` legs contribute to
`durable_delta`.

## Deviations from the mission sketch (fidelity beats sketch)

1. **The top-level amount is ZEROED, not the input amount.** Prod
   `build_crac_receipt` writes `amount: Narith(0u64.into())` on the top-level
   `TransferContent` with the comment "real amount is on the internal op, so
   we zero it" (`:313-317`; same on the failed path, `:467`). The class-(i)
   "first-crossing value" convention lives on the SYNTHETIC INTERNAL transfer
   (`amount.clone()`, `:281` / `:432`), not on the header. Theorem 2 proves
   both halves: main-transfer slot == input amount, header == 0.
2. **The event is conditional, not unconditional.** The CRAC event is emitted
   only when `crac_id` is `Some` (`:225` / `:372`); modeled as `has_event:
   bool` with `evix ∈ {0,1}` offsetting all positions. When present it is at
   index 0 (RFC: "the CRAC event is always the first internal operation",
   comment `:212`).
3. **`build_failed_crac_receipt` does NOT re-mark the caller-passed
   internals.** Only the event is constructed BackTracked (`:414`; prod unit
   test `build_failed_crac_receipt_backtracks_event`, `:2215`).
   `pre_transfer_internals` (alias-forwarder originations) KEEP their applied
   status by design (`:367-369` — their storage effects are persistent), and
   `internal_receipts` pass through unchanged (`:442`). Backtracking of
   would-be-applied execution internals happens UPSTREAM in
   `tezos_execution`'s `transform_result_backtrack` (covered by the mirtrig
   spike's `backtrack_applied` model). Theorem 4 is therefore stated as: the
   builder's own additions contribute 0 to the durable delta, so the failed
   receipt's delta equals the delta of what was passed in — with the
   corollary giving delta 0 when the inputs carry no applied transfer leg
   (the actual call-site situation: pre are originations, rest is already
   backtracked).

## Fidelity ledger (model collapse vs prod at 92c762837e)

| Collapsed | Prod | Model |
|---|---|---|
| Event payload/type encoding | Micheline encode against a sponsored kernel gas counter, `:240-256` / `:385-401` (L2-1464) | opaque `IOp::Event(Stat)` tag; the encode-cannot-OOG property is out of scope here |
| Op kinds | `InternalOperationSum::{Transfer, Origination, Event, ...}` | `IOp::{Transfer(u64, Stat), Origination(Stat), Event(Stat)}` — only Transfer carries the delta-relevant amount |
| Amounts | `Narith` (arbitrary precision) | `u64` lifted to `Int` for sums (no overflow at logic level) |
| Nonces | `next_nonce` threading with `saturating_add` (`:257-258`, `:402-403`); placeholders renumbered block-wide from list POSITION (`:218-221`) | dropped — positions are what matters, and positions are exactly what `theorem_rb_layout` pins |
| Sender/destination/parameters | `sender_contract`, `destination`, `Parameters` cloned onto the synthetic transfer (`:278-284`) | dropped — value-field convention only; the source/sender aliasing facts are covered by prod unit tests `:1995`, `:2123` |
| Transfer result payload | `ContentResult::Applied(target)` / `Failed(ApplyOperationErrors)` | collapsed to `Stat` |
| Top-level wrapper | `OperationDataAndMetadata` envelope, zero fee/counter/gas/storage (`:307-323`), zero signature, blake2b hash, serialization `Err` paths (`:329-333`) | `Receipt { top_amount, top_applied, internals }`; serialization failure paths not modeled (assembly is total) |
| `TransferSuccess::default()` top-level result (`:295`, `crac_top_level_applied_result` `:97-99`) | synthetic Applied wrapper, gas/storage on internals | `top_applied: bool` |
| Gas/sponsoring | sponsored event encode, `consumed_milligas` 0 on the event (`:270`, `:417`) | not modeled |

`durable_delta` (sum over Applied internal transfer legs) is the spike's
DEFINITION of the reconciliation an auditor performs on durable state — the
anti-promise is then a theorem: that sum reads only the legs
(`theorem_rb_header_label`), and for both builders its value is determined by
the legs with the header pinned to 0.

## Solver lessons (new)

- **`proof_assert!(lemma(args); true)` hops can be TOO WEAK for multi-lemma
  chains.** The hop only materializes the lemma term (triggering the `_def`
  axiom); the `_spec` axiom is quantified WITHOUT a syntactic trigger, and
  with 3 split instances + 2 congruence instances + arithmetic needed at
  once, provers at `-t 2` fail to E-match them all. Fix: write each hop as
  `proof_assert!(lemma(args); <explicit instance equality>)` — each becomes
  its own VC (discharged with the single relevant instance) and lands as a
  ground hypothesis for the final ensures. Both delta theorems went from ✘
  to ✔ with no other change.
- Enum constructors WITH payloads (`IOp::Transfer(amount, Stat::Applied)`,
  `amount` a program `u64`) work fine as structural-equality terms in
  `#[ensures]` — no need for accessor predicates.
- Nested `match` in a `#[logic]` body (match on `IOp`, then on `Stat`)
  translates cleanly to Why3 nested matches; the solvers reduce
  `leg(Event _ ) = 0` / `leg(Transfer a Applied) = a` definitionally once the
  index fact `s[k] == <constructor>` is in context.
- `delta_range(s, lo, hi)` with `#[variant(hi - lo)]` plus a split lemma
  (`#[variant(hi - mid)]`) and an offset-congruence lemma (`#[variant(n)]`)
  is a reusable pattern for sums over CONCATENATION-shaped vectors built by
  push/extend — avoids any `subsequence`/`push_back` hopping entirely.

## Files

- `src/lib.rs` — model + theorems (13 proved goals: 2 builders, 5 theorems,
  2 copy helpers, `extend_copy`, `delta_range`, 2 lemmas).
- Final line: `Proved (13 files) ✔`
