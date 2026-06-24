# 09 — Constantes & formules paramétriques de gas par instruction

> **Domaine** mir-vs-proto · **Sévérité max** 🔴 · **Axes** B2, B4, B5, B13 · **Statut** ✅ OPUS — 1 🔵 NOUVEAU (UPDATE_N typecheck cost manquant) ; 6 réfutés — workflow `wypa9o05n`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Recenser toute divergence de coût d'instruction (constantes re-benchmarkées, formules `>>`/troncatures, taille bigint, coûts COMB) entre `gas.rs` et `michelson_v1_gas_costs_generated.ml` (alpha).

## Invariant à prouver
Pour chaque instruction et chaque input, `gas_mir(instr, input) == gas_L1(instr, input)` au milligas près.

## Modèle de menace
Toute divergence facturée sur un step modifie le gas total du receipt → **split de consensus** (receipts divergents entre nœuds).

## Zones de code
- **L1** : `michelson_v1_gas_costs_generated.ml` (`cost_N_I*`), `michelson_v1_gas.ml:35` (`z_bytes = ceil`), `gas_input_size.ml`.
- **mir** : `gas.rs:340-470` (constantes interpret_cost), `:189` (`INSTR_STEP=220*2`), `:534-548` (`FRAME_PUSH=100`/`STACK_PUSH=500`), `:748` (`mul_int`), `:772` (`ediv_int`), `:233` (`timestamp_decoding`), `:933` (`comparable_size`), `:1269` (`pair_n`), `byte_size`.

## Checklist d'attaque
- [ ] Constantes re-benchmarkées : `DROP=20`(L1 10), `DUP=45`(10), `PUSH=60`(10), `UNIT=55`(10), `INTERPRET_RET=130`(15).
- [ ] `INSTR_STEP=220*2` (« step facturé 2× plus souvent ») — facteur 2 uniforme ?
- [ ] Surcharges **sans équivalent L1** : `FRAME_PUSH`, `STACK_PUSH` (host-memory) ajoutés sur OpenExec/OpenView/OpenDip/OpenMap → à valider comme acceptés par le consensus L2.
- [ ] Constantes sourcées **Nairobi** (017) et non alpha : `TRANSFER_TOKENS=120`, `SET_DELEGATE=75`, `undip`.
- [ ] Formules `>>` : `add_num`, `mul_int/nat` (log2 `ilog2+2`), `ediv_*`, `and/or/xor`, `lsl/lsr`, `concat`, `slice`, `blake2b/keccak/sha`, `compare` — chaque terme `>>k` et constante additive ⟷ L1, mêmes points de troncature.
- [ ] **Taille bigint** (B4) : L1 `z_bytes=ceil`. mir `byte_size=ceil` (OK add/sub/mul) MAIS `comparable_size` utilise `n.bits()/8=floor` pour Nat/Int/Timestamp → divergence floor/ceil sur clés entières de map/set ?
- [ ] COMB (B13) : `interpret_cost::pair_n=50+15*(size−2)`, `unpair_n`, `get_n` ⟷ `cost_N_IComb*` ; et `tc_cost::*` ×50 (typecheck) appelé au bon endroit. `saturating_sub` ⟷ `S.sub` floor.

## Findings confirmés

> **Famille « charges de gas de typecheck omises par MIR »** — issue d'une **bisimulation différentielle** MIR `typechecker.rs` ⟷ L1 `script_ir_translator.ml` sur tous les `Gas.consume` du chemin de typecheck/parse (workflow `wl013o95k`, 2026-06-19). L1 facture, MIR omet. **Toutes 🔵** : typecheck-only, **bornées**, **pas de divergence inter-nœuds** (même MIR partout ; runtime cohérent) → affaiblissement marginal de la garde DoS parse-time + déviation du compte de gas L1. **Toutes NON TROUVÉES dans Linear** (l'axe typecheck de L2-1316 n'a jamais été itemisé ; seul l'axe interprétation a eu L2-1384/L2-155x).

| # | Item | L1 charge | MIR (omission) | Helper |
|---|------|-----------|----------------|--------|
| F1 | `UPDATE n` | `proof_argument n` — `script_ir_translator.ml:3142` | `typechecker.rs:3200-3213` | `tc_cost::update_n` (`gas.rs:306`) existe, **0 call-site** |
| F2 | `DUP n` | `proof_argument n` — `:2914` (variante `[n]` seulement) | `typechecker.rs:2532-2543` (DUP et DUP n fusionnés → ni l'un ni l'autre facturé) | **aucun helper** `tc_cost::dup_n` |
| F3 | `SELF %entrypoint` | `find_entrypoint_cycle` par nœud Or — `:1293`/`:4471` | `typechecker.rs:3266-3281` (`HashMap.get()` non facturé) | — |
| F4 | littéral `string` (`parse_data`) | `cost_CHECK_PRINTABLE` (=10·len+15) par littéral — `parse_string` | `typechecker.rs:4411` (branche `(T::String,V::String)`, pas de charge ; check fait non-métré au lexer) | — |
| F5 | nom de vue `VIEW` / toplevel | `cost_CHECK_PRINTABLE` — `:1960` (`parse_view_name`) | `check_view_name` (`typechecker.rs:409-426`) sans gas | — |

**Détail commun.** Coefficient identique côté MIR (50·depth / 10·len+15) — donc ce n'est **pas** une différence de valeur re-benchmarkée mais une **charge absente** (trou). Bornes : `n<1024` (validate_u10) → ≤~51k/instr pour F1/F2 ; nom de vue ≤31 chars pour F5 ; F3 borné par la taille du type paramètre (déjà métrée au parse) ; F4 borné par la taille du littéral (scan O(n) effectué quand même, donc pas du compute non métré qui s'échappe — juste sous-facturé). Aucun mint/steal/corruption ; impact = garde DoS parse-time un peu plus faible que L1 + divergence d'accounting de gas typecheck vs L1.
**Fix** : ajouter le `gas.consume(...)` manquant dans chaque branche (créer `tc_cost::dup_n` et un `tc_cost::check_printable(len)` au passage).

## Candidats écartés
6 candidats réfutés (overflow formules paramétriques, charge avant/après op, coût COMB runtime, coût des boucles). Détail : transcript `wypa9o05n`. Bisimulation : sur ~26 sites de gas typecheck comparés, les autres (DROP/DIG/DUG/DIP n, PAIR/UNPAIR/GET n, parse_ty par nœud, ty_eq, coût flat par instruction) **matchent** (charge présente des deux côtés) ; MIR sur-facture même parfois (`ensure_prop` Packable/Comparable que L1 ne facture pas).

## Vecteurs de test
Diff tabulaire constante-par-constante (idéal Haiku) ; entiers aux frontières d'octet (127/128/255/256) ; combs profondeur 2/3/4/5/100 ; inputs aux puissances de 2 des seuils de shift.
