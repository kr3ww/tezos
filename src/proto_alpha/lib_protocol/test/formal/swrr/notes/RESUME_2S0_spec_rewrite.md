# SWRR spec rewrite — RESUME (checkpoint 2026-05-27)

## One line
Mid-rewrite of `theories/SwrrSpec.v`: replace the (false-for-abstract-order) strict
credit bound `−S₀ < c < S₀` with `−S₀ < c < 2·S₀`, under a `max_stake_third`
precondition, `order` kept abstract. **Mechanical file-ops DONE; bound-layer edits NOT
started. Nothing committed.**

---

## Why this rewrite (decided with Zay)

- Legacy `credit_bound` (`SwrrSpec_legacy.v:1479`):
  `is_valid_cycle_entry st_entry → reachable_in_cycle st_entry st → credit_bound_inv st`,
  with `credit_bound_inv := ∀d, −S₀ < c_d < S₀` (strict, `SwrrSpec_legacy.v:300`).
- For the **abstract** `order` (a `Parameter`; any strict total order), the strict `S₀`
  bound is **FALSE**: under a lowest-id order (a valid abstract order) credit overshoots
  to ~1.25·S₀, even under `stake_multiplicity_bound`.
- **CORRECTION #1 — do not re-forget.** That overshoot is a **tiebreak artifact**. Under
  the *proto* order (`swrr_sampler.ml`: dynamic "first-in-credit_list", history-dependent,
  lines 178–219) and other realistic orders, credit stays `≤ S₀` (it only *touches* S₀ at
  the `stake_multiplicity_bound` boundary — a `<`-vs-`≤` nit). So `credit_bound` is
  essentially true under the proto order; it is false only for adversarial abstract orders.
- Decision: keep `order` **abstract** (it is already a strict total order:
  `order_total/antisym/irrefl/trans`, `SwrrSpec.v:127–133`). Since the bound must then hold
  for ALL orders, move to **`2·S₀`** (true with margin: observed sup ~1.25 across tested
  orders/configs; never near 2). Recovering the tight `S₀` is deferred and would require
  *fixing* the order (stake-aware or pkh).
- Precondition simplified `stake_multiplicity_bound → max_stake_third_bound` (`3·s_d ≤ S₀`,
  BFT-natural). The whole `stake_multiplicity_bound` / `no_duplicate_stakes` / F-01 layer
  existed only to push the **tight** S₀ boundary; F-01's duplicate CEs reach `c = S₀ < 2·S₀`,
  fine under 2·S₀.
- **CORRECTION #2 — do not re-forget.** `c < 2·S₀` under *bare* `max_stake_third` is
  **CONJECTURAL** (no sweep run, per Zay's call). If it fails under high multiplicity,
  fall back to `stake_multiplicity_bound`. This is exactly why it is stated as a
  `Hypothesis`, not a theorem.

---

## Checkpoint state (working tree, NOT committed)

- `git mv theories/SwrrSpec.v → theories/SwrrSpec_legacy.v`  (reference; NOT in `_CoqProject`)
- fresh `theories/SwrrSpec.v` = `cp` of legacy (byte-identical for now; **edit THIS one**)
- `git mv theories/DeltaInv.v → theories/DeltaInv_legacy.v`  (the false-S₀ discharge; obsolete; NOT in build)
- `_CoqProject`: removed the `theories/DeltaInv.v` line. Build is now
  `SwrrSpec → SwrrInfra → SwrrExtraction`. `DeltaInv` was a **leaf** (nothing imports it;
  `SwrrInfra`/`SwrrExtraction` import only `SwrrSpec`), so dropping it is safe.
- **Tree compiles at this checkpoint** (fresh `SwrrSpec.v` = old spec; build = old minus DeltaInv).
- `git status`: 2 renames + untracked fresh `theories/SwrrSpec.v` + `_CoqProject` edit + `notes/`.

---

## Bound-layer batch (do in fresh `theories/SwrrSpec.v`; compile per step)

1. **Relocate** `lookup_credit_succ` (`DeltaInv_legacy.v:1884`) and, if needed,
   `sum_credits_state_at_step_clean` (`DeltaInv_legacy.v:678`) into `SwrrSpec.v` *before*
   the bound layer (operational lemmas the lower-bound proof needs). First check whether the
   single-tick `tick_preserves_sum_credits` (`SwrrSpec.v:953`) lets you avoid the n-fold one
   (the proof below inducts single-tick on `is_valid_cycle_entry`).
2. `is_valid_cycle_entry` (`~:1193`): `stake_multiplicity_bound st` → `max_stake_third_bound st`.
3. `credit_bound_inv` (`:300–302`): upper `d_credit d < s_total` → `d_credit d < 2 * s_total`
   (keep lower `- s_total < d_credit d`).
4. Replace `Hypothesis credit_bound` (`:1479`) with three declarations:
   - `Theorem credit_lower_bound` — **PROVEN (colleague's contradiction).**
     `∀ st, is_valid_cycle_entry st → Forall (λ d, - total_stake st < d_credit d) st`.
     Induction on `is_valid_cycle_entry`: base = clean genesis (`c=0 > −S₀`, `S₀>0`);
     step = winner via `winner_credit_plus_stake_pos` (`SwrrSpec.v:1405`, which *is* the
     colleague's `c'_w > 0` via conservation), losers via IH + `s_d ≥ 0`. Needs a
     conservation lemma `total_credit_zero : is_valid_cycle_entry st → sum_credits st = 0`
     (induction; step = `tick_preserves_sum_credits`).
   - `Hypothesis credit_upper_bound` — **the ONLY assumption.**
     `∀ st_entry st, is_valid → reachable → Forall (λ d, d_credit d < 2 * total_stake st) st`.
   - `Lemma credit_bound` — assemble lower theorem + upper hypothesis → `credit_bound_inv st`.
5. Excise dead `bracket_inv` machinery + the now-unused `stake_multiplicity_bound` definition.
6. Re-derive `P1_proportionality` (`~:1590`) and `P3_dispersion` (`~:1690`) against `2·S₀`:
   they need `|c_i(R)| ≤ 2·S₀`; `c ∈ (−S₀, 2·S₀) ⇒ |c| < 2·S₀`. Main work = `lia` adjustments
   for the asymmetric bound (P1 quantity = `|c_i(R)|`, entry credit 0).
7. `rocq makefile -f _CoqProject -o Makefile.coq` (or `coq_makefile`); `make -f Makefile.coq`;
   iterate to green. Then `Print Assumptions credit_bound` should show **exactly**
   `credit_upper_bound`. Finally update `findings/DIVERGENCE_FINDINGS.md §F-02` (note the
   `S₀ → 2·S₀` move + the retired DeltaInv discharge).

---

## Colleague's lower-bound proof (verbatim)

> « Pour un step k quelconque, on rajoute les stakes aux crédits (`c'_d` crédit
> intermédiaire), et on choisit le meilleur. S'il est négatif, alors tous les autres crédits
> sont négatifs, or c'est impossible car `∑ c'_i = S₀`. Donc `c'_gagnant > 0`, donc au prochain
> step `c_gagnant = c'_gagnant − S₀ > −S₀`. C'est par contradiction. »

This is exactly `winner_credit_plus_stake_pos` (already proven, `SwrrSpec.v:1405`). The full
induction wraps it: losers via IH + `s_d ≥ 0`; base via clean genesis. Equivalent to the §6.1
direct argument in `F02_explanation_fr.md`.

---

## Discipline reminders
- No commit unless Zay says "commit". No `sed` on `.v`/`.ml` (Read + Edit only).
- `credit_upper_bound` stays a `Hypothesis` — spec becomes SOUND (true-conjectured assumption)
  vs the old false-for-abstract-order strict bound; the PROOF of `c < 2·S₀` is still open
  (same reachability-difficulty class as F-02; only `c < (D−1)·S₀` is trivially provable —
  too weak for P1).
- Lens: this whole episode confirmed the protocol tiebreak is load-bearing; always test a
  credit-bound claim across multiple tie-break orders (incl. the proto one) before concluding.
