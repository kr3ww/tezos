# 56 — Sub-block / SBL : production de bloc tx-par-tx (replay/idempotence)

> **Domaine** kernel · **Sévérité max** 🟡 · **Axes** fresh-lens 2026-06-19 · **Statut** TODO

## Objectif
Auditer le chemin d'exécution **transaction-par-transaction** (`sub_block.rs`, flag `etherlink.sbl=true`), distinct de `block.rs::produce` (déjà couvert), où le `BlockInProgress` est **lu/réécrit entre chaque tx**.

## Invariant à prouver
Reprendre un BIP persistant et exécuter une tx supplémentaire est idempotent ; pas de duplication/perte de receipt ; pas d'exécution concurrente de la même tx sur le même BIP.

## Modèle de menace
Corruption / replay : `michelson_index`/`index` mal repris, ou deux exécutions de la même tx → receipts dupliqués/perdus. Liveness : `RebootNeeded` sur une single-tx → `bail!` "Critical".

## Zones de code
- `kernel/src/sub_block.rs` (393 l.) : `SingleTxExecutionInput`, `AssembleBlockInput`, `handle_run_transaction` (`:249` match `block_number`), `:246-308` (relecture/réécriture BIP, `repush_tx` `:289`), `:304` (`bail!` RebootNeeded).

## Checklist d'attaque
- [ ] `handle_run_transaction` : la reprise vérifie-t-elle plus que `block_number` ? Deux runs de la même tx sur le même BIP → dédup ?
- [ ] `michelson_index`/`index`/nonce repris correctement entre tx (pas de réutilisation/saut) ?
- [ ] `repush_tx` idempotent ? recompute par tx cohérent avec `block.rs::produce` ?
- [ ] `RebootNeeded` sur single-tx lourde → wedge SBL (liveness) ?

## Findings confirmés
| Sév | Titre | kernel (fichier:ligne) | Scénario | Impact | Statut |
|-----|-------|------------------------|----------|--------|--------|
| _(à investiguer)_ | | | | | |

## Candidats écartés
_(vide)_
