# Methodology — proof-driven specification for NAC/CRAC

How this verification campaign is run, and the rules that keep its
knowledge from evaporating. Inherited from `../michelson-fv/` (spike
crates, recopy + fidelity ledger, no admits) and extended with the
practices below.

## 1. The dashboard is the product; the repo is the validator

- **Single self-contained artifact**: the rendered page
  [`nac-creusot-spec.html`](./nac-creusot-spec.html). A reader must be
  able to understand *what is formalized* — proof status, the design
  invariants, the full specification, the proven Pearlite contracts
  (verbatim, in collapsible blocks), the assumptions and their trust
  story — **from the page alone**, without opening the repository.
- **The repository exists to validate**, not to explain: clone the
  branch, `cargo creusot` per spike, watch for `Proved (N) ✔`. The page
  carries one button to the repo for exactly that purpose.
- Consequence: any information that exists only in a chat transcript, a
  commit message, or someone's head is considered **lost**. If a proof
  session produces an insight, it lands in markdown (see § 2) and on the
  page in the same session.

## 2. Invariant capture — proofs are a spec-discovery instrument

The most valuable outputs of deductive verification here have not been
the green checkmarks but the **invariants the proofs forced us to
write down** (e.g. `frame_capital`, the snapshot-path constancy, the
INV-J2 correction). Rules:

- Every time a proof iteration forces a new invariant, precondition,
  or correction — anything the code relied on but nowhere stated —
  record it **immediately**:
  1. in the spike's `SPIKE-FINDINGS.md` (technical detail, evidence,
     file:line), and
  2. on the dashboard page, in the **Design invariants** section
     (readable statement, formal anchor, what breaks without it,
     provenance).
- An invariant entry must answer four questions: *What does it say?*
  (plain language) — *Where is it machine-checked?* (predicate/theorem
  + spike) — *What breaks without it?* (ideally a proven
  counterfactual theorem, e.g. `theorem_multi_path_revert_gap`) —
  *Where does prod rely on it?* (file:line, battle-test refs).
- Spec corrections must be **validated against downstream code** before
  being recorded as corrections (is the consumer really tolerant of
  the weaker invariant? is the discipline really guaranteed at every
  call site?) — with file:line evidence in the findings. A correction
  without that check might be papering over a real bug.
- Invariants that prod relies on implicitly are candidates for
  **upstreaming as code comments** (or debug assertions) next to the
  code that depends on them.

## 3. Fidelity discipline

- Production code is **recopied** into spikes; every divergence is an
  entry in the spike's fidelity ledger (P/PJ/A-numbered), each with a
  risk argument. "Verbatim" claims must be literally true.
- Theorems are stated at the **exact spec shape** wherever possible
  (prod wrappers included — cf. the u64-cap audit fix); when a proven
  statement is weaker than the target (e.g. u128 vs U256), the page
  shows both, the target captioned as *pending*.
- Trust boundaries are explicit and minimal: reference implementations
  (proven) over `extern_spec`/`#[trusted]` whenever feasible; what
  remains assumed is listed in the page's Assumptions table.

## 4. Status hygiene

- The dashboard table is the **single source of truth** for what is
  proven; § 6 milestone callouts are a *dated log* and must end with a
  pointer back to the dashboard.
- Per-property badges say *Proved* only for machine-checked statements;
  partial scopes carry their caveat in the badge line (e.g. "u128
  scale, delta P1").
- After any proof change: re-run the full sweep (`cargo creusot` in
  every spike), rebuild the page (`make nac-creusot-spec.html` in the
  spec repo), refresh the in-tree copy, commit both together.

## 5. Solver-engineering lessons

Kept where the next prover session will find them: each spike's
`SPIKE-FINDINGS.md` § Notes (index-natural quantifiers, one-hop asserts,
assert ordering, unfold micro-lemmas, `len ≤ old_len` bounds for
subsequence axioms, Box cons-lists for recursive types, …). New lessons
go there, not in commit messages.

## 6. Sources of confidence — master code and proofs only

Adopted 2026-06-10. A property's status is grounded in exactly two things:

1. **Review of the `tezos/tezos` master kernel code** — cited as
   `file:line` at a named commit.
2. The **Creusot proofs** in this campaign.

The internal battle-test corpus (`H-`/`F-` identifiers) is **not a
confidence source**. A finding's age, build, severity, or "confirmed"
status does *not* establish that master is affected — findings are tested
on specific (often older) builds and may be fixed, stale, or
build-specific. Rules:

- Every **Target** ("prod-violated") badge **must** cite a master-code
  `file:line` showing the violation. A claim resting only on a finding is
  marked *"not yet re-verified against master"* and carries **no
  confidence weight** (badge: Partial/pending, never Target).
- Battle-test references, where kept, are **informal motivation** ("why
  this property is worth specifying") and clearly marked non-authoritative.
- Pin the commit and prefer re-checking against `origin/master`; a stale
  pin is itself a risk.

This rule was adopted after a NAC-DEPTH badge was wrongly set to Target by
trusting a "confirmed" finding (H-0197) instead of reading the code; the
re-read showed the unified depth counter is present on master and the
finding was on older builds. The lesson generalizes: **read the code.**
