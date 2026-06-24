# 59 — Valeurs de contexte câblées (VOTING_POWER, TOTAL_VOTING_POWER, MIN_BLOCK_TIME)

> **Domaine** mir-vs-proto · **Sévérité max** 🟡 · **Axes** fresh-lens 2026-06-19 · **Statut** TODO (probablement by-design — à confirmer/documenter)

## Objectif
Vérifier les valeurs de contexte que mir renvoie en dur vs ce que L1 fournit, et trancher : by-design assumé ou divergence à corriger/documenter.

## Invariant à prouver
Soit mir fournit les vraies valeurs de contexte comme L1, soit l'écart est intentionnel, documenté, et sans impact sur les contrats portés depuis L1.

## Modèle de menace
Corruption d'état applicatif silencieuse : un contrat Michelson porté de L1 (gouvernance/DAO/multisig pondéré) calcule faux sur Tezos X. Divergence d'équivalence L1 (déterministe, pas de fork interne).

## Zones de code
- `tezos_execution/src/mir_ctx.rs:294` (`voting_power → 0`), `:302` (`total_voting_power → 1`), `:286` (`min_block_time → 1`).
- L1 réf : `script_interpreter.ml` `IVoting_power`/`ITotal_voting_power` → `Vote.get_*` ; `IMin_block_time` → `Constants.minimal_block_delay`.

## Checklist d'attaque
- [ ] `VOTING_POWER`/`TOTAL_VOTING_POWER` ≡ (0, 1) : intentionnel (pas de staking sur Tezos X) ? documenté ? un contrat de gouvernance porté de L1 calcule-t-il un quorum toujours nul ?
- [ ] `MIN_BLOCK_TIME` ≡ 1 : couplé au block-time réel de la L2 ou lu depuis storage (anti-pattern AGENTS §3 si câblé) ?
- [ ] Autres valeurs de contexte câblées (LEVEL/NOW/CHAIN_ID…) à vérifier vs valeurs réelles du kernel.

## Findings confirmés
| Sév | Titre | mir (fichier:ligne) | L1 | Impact | Statut |
|-----|-------|---------------------|----|--------|--------|
| _(à investiguer ; vraisemblablement by-design)_ | | | | | |

## Candidats écartés
_(vide)_
