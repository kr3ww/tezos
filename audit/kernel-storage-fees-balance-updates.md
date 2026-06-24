# 57 — Storage fees Michelson : équilibre des balance updates (mint/burn)

> **Domaine** kernel · **Sévérité max** 🟡 · **Axes** fresh-lens 2026-06-19 · **Statut** TODO (lentille Auditeur Financier)

## Objectif
Tracer wei-par-wei le burn de frais de stockage Michelson : les `BalanceUpdate` (Debited payer / Credited StorageFees) doivent **sommer à zéro**, et les constantes doivent correspondre à L1.

## Invariant à prouver
`Σ BalanceUpdate == 0` pour chaque burn de storage ; `storage_limit_remaining` ↔ `burn_tez` ↔ balance updates cohérents ; constantes (`ORIGINATION_SIZE`, `COST_PER_BYTES`) == L1.

## Modèle de menace
Mint/burn si les balance updates ne s'équilibrent pas, ou si le burn diverge du `storage_limit` consommé ; divergence des constantes vs L1 (storage gratuit/surfacturé).

## Zones de code
- `tezos_execution/src/storage_fees.rs` (1446 l.) : `burn_storage_fee` (`:42`), `compute_storage_balance_updates` (`:74`), `BalanceUpdate` Debited/Credited (`:84-95`), `checked_sub` du `storage_limit`, constantes `ORIGINATION_SIZE`/`COST_PER_BYTES`.
- L1 réf : `src/proto_023_PtSeouLo/lib_protocol/fees_storage.ml`, `contract_storage.ml`.

## Checklist d'attaque
- [ ] `compute_storage_balance_updates` : Debited(payer) + Credited(StorageFees) == 0 sur tous les chemins (succès, échec partiel) ?
- [ ] `checked_sub` du `storage_limit_remaining` : underflow géré (pas de wrap, release) ?
- [ ] Constantes `ORIGINATION_SIZE`/`COST_PER_BYTES` == L1 (sinon storage divergent) ?
- [ ] Burn sur op backtrackée : reverté correctement (cf. atomicité #21) ?

## Findings confirmés
| Sév | Titre | kernel (fichier:ligne) | Scénario | Impact | Statut |
|-----|-------|------------------------|----------|--------|--------|
| _(à investiguer)_ | | | | | |

## Candidats écartés
_(vide)_
