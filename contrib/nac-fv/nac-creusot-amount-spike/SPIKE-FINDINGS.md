# nac-creusot-amount-spike — findings

**Status: Proved (64 files) ✔ — no admits, no `#[trusted]`.**

The M1 value layer of the NAC Creusot spec (tezos-x `docs/nac-creusot-spec.md`
§ 4.1): a proof-friendly rewrite of `format_tez_amount` / `parse_tez_amount`
(`tezosx-types/src/headers.rs:160-247`, commit `968266fcd8`), fully verified
against a logic denotation, up to the three NAC-VAL theorems.

## What is proven

### Stage A — decimal numeral core
- `format_uint`: canonical ASCII decimal (digits only, exact `dec_value`
  denotation, no leading zero).
- `parse_uint`: **iff** characterization — `Some(v)` exactly on non-empty
  all-digit strings whose value fits, with `v` the denotation; `None`
  otherwise (overflow case justified by a prefix-monotonicity lemma).
- Round-trip `parse_uint ∘ format_uint = id`.

### Stage B — the tez fraction assembly (prod structure)
- `format_tez_amount` (zero short-circuit, divmod, left-pad to `decimals`,
  trailing-zero strip): the output has a first-dot split that is
  **parseable, has `≤ decimals` fraction digits, and denotes exactly
  `amount`** in `10^-decimals` units.
- `parse_tez_amount` (first-dot split, full-part digit validation **before**
  truncation, ADR L2-1004 truncation, right-pad, checked assembly):
  **two-sided characterization** — `Some(v)` ⟺ the input is parseable, and
  then `v` = the denotation `tez_den`; `None` ⟺ not parseable (malformed,
  non-digits, or denotation > u128::MAX). This pins the accepted grammar
  (NAC-VAL-4) in both directions: rejecting a valid amount *and* accepting
  whitespace/sign/exponent/second-dot are machine-obligation failures.
  *(The `Some ⟹ parseable` direction was added by the 2026-06-10 fidelity
  audit — the first version proved only value-correctness on `Some`.)*

### Stage C/D — the NAC-VAL theorems (inner pair, then prod wrappers)
- **`theorem_tez_roundtrip`** (NAC-VAL-1 at d=6, NAC-VAL-2 at d=18):
  `parse(format(amount, d), d) = Some(amount)` — no value distortion
  through the `X-Tezos-Amount` header at either runtime's precision.
- **`theorem_no_mint_crossing`** (NAC-VAL-3):
  `parse(format(amount, 18), 6) = Some(⌊amount / 10¹²⌋)` — the EVM→Michelson
  crossing is **floor, never ceiling**: at most `10¹² − 1` wei of dust is
  destroyed per crossing, none created. Core lemma: digit truncation **is**
  Euclidean division (`lemma_trunc_is_div`, lifted to denotations by
  `lemma_den_scale`).
- **Spec-exact wrapper theorems** (2026-06-10 audit, stage D): the spec's
  NAC-VAL-1/3 are stated over the production wrappers `format_tez_from_mutez`
  / `parse_tez_to_mutez` (`headers.rs:126-158`), whose one semantic addition
  is the **u64 cap** ("TEZ amount too large for mutez"). The wrappers are now
  modeled and the theorems restated at the exact spec shape:
  `theorem_mutez_roundtrip_exact`
  (`∀ m: u64. parse_to_mutez(format_from_mutez(m)) = Some(m)`) and
  `theorem_no_mint_to_mutez_exact`
  (`⌊w/10¹²⌋ ≤ u64::MAX ⟹ parse_to_mutez(format_from_wei(w)) = Some(⌊w/10¹²⌋)`).
  Not modeled (no semantics): the wrappers' error-message mapping, and
  `parse_tez_to_wei` (pure pass-through).

## Fidelity ledger (model → prod deltas)

| # | Delta | Risk |
|---|-------|------|
| P1 | amounts are `u128`, prod uses `U256` | for the NAC-VAL domain (≤ u64::MAX·10¹² < 2¹⁰⁵) behaviour is identical; full-range fidelity = the planned U256 `extern_spec` model. The int-part overflow threshold differs (2¹²⁸ vs 2²⁵⁶) — same `Ok`/`Err` partition at protocol-relevant magnitudes |
| P2 | strings are `Vec<u8>` ASCII, prod uses `String`/`format!` | same byte sequences; `format!`/`from_dec_str`/`trim_end_matches` re-implemented as proven loops |
| P3 | prod's whitespace / leading-`'-'` pre-checks dropped | same `Ok`/`Err` partition: those characters fail the digit validation that follows; only the error *message* differs |
| P4 | `"0"` short-circuit compares `len==1 && s[0]==b'0'` vs prod string equality | identical |
| P5 | `split_once('.')` modeled as first-dot scan | identical semantics (a second dot lands in the fraction and fails digit validation, as in prod) |

## Solver engineering lessons (for the next spikes)

1. **Index-natural quantifiers.** Write frame/copy postconditions as
   `result[j] == src[j - offset]` (quantify over the *result* index), never
   `result[offset + j] == src[j]`: syntactic E-matching cannot solve
   `j' = j - offset`, and `all_digits`-style facts silently die.
2. **One-hop asserts in error branches.** When a postcondition needs a
   3-to-5-step chain (value > MAX ⟹ den > MAX ⟹ ¬parseable), assert the
   intermediate denotation fact (`tez_den(...) > MAX`) explicitly — huge
   contexts make provers miss multi-hop chains regardless of time budget.
3. **Assert order = axiom availability.** Conjuncts of one `proof_assert!`
   are split and do *not* see each other; order separate asserts so each is
   an axiom for the next.
4. **Unfold lemmas.** A goal that needs simultaneous definition unfolding +
   rewriting (`tez_den`+`flen`+`subseq_full`) wants a dedicated micro-lemma
   per shape (`lemma_den_unfold18/6_lo/6_hi`).
5. Bool-form lemma wrappers (`*_holds`) with guarded invocation
   (`cond ==> wrapper(...)`) remain the way to use lemmas from executable
   code (pattern inherited from mir-creusot-decode-wl-exec).

## 2026-06-11 — NAC-RCPT-VAL dust bound (session target 2)

`theorem_rcptval_dust_bound` (Proved, 65 ✔ total): on the wei→mutez
crossing, `reported_wei − durable_mutez·10¹² = wei mod 10¹² < 10¹²` —
divergence class (ii) of NAC-RCPT-VAL is now machine-checked as a
corollary of the floor chain. Classes (i)/(iii)/(iv) still need one master
read each. First-shot green; the Euclidean link needed only two one-hop
`proof_assert!`s.

## 2026-06-11 — fidelity-audit ledger addition

P6: `pow10_exec` narrows `decimals` to {6,18} via `requires`; prod
`U256::exp10` is total. Benign (matches all call sites), now documented.
Line-cite refresh: headers.rs sites moved +17 on master (content unchanged).
