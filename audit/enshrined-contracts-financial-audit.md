# 54 — Audit financier de `enshrined_contracts.rs` (contrats système, mint/burn)

> **Domaine** kernel · **Sévérité max** 🔴 · **Axes** fresh-lens 2026-06-19 (plus gros module, jamais sujet primaire) · **Statut** TODO (à passer au pipeline find→verify + lentille Auditeur Financier)

## Objectif
Revue **ligne-à-ligne / auditeur financier** du plus gros module du kernel (`tezos_execution/src/enshrined_contracts.rs`, ~5461 l.) : ledger natif, ticketer, contrats FA/ERC-20 enshrined, dispatch CRAC. C'est le **vecteur mint/burn direct** identifié en tête d'index, jamais audité comme sujet principal (seulement référencé en passant par 9 fiches CRAC).

## Invariant à prouver
Toute création/destruction de valeur dans ce module est autorisée et conservée ; chaque crédit a un débit correspondant ; aucun chemin ne permet de mint/burn sans contrepartie ; les conversions de montant (wei/mutez/decimals/ABI) sont fidèles.

## Modèle de menace
**Mint/burn non autorisé** sur les contrats privilégiés ; double-crédit ; débit/crédit non appariés ; autorisation manquante sur un entrypoint système.

## Zones de code
- `tezos_execution/src/enshrined_contracts.rs` (module entier) — notamment : `dispatch_crac_call`, chemins ERC-20 (`:312/1114` `abi_encode_address_uint256`, `:1124/1127` rejet négatif/overflow), `From<TransferError> for CracError` (`:56-113`, catch-all), `inject_context_headers`, classification d'origine, ledger natif.

## Checklist d'attaque
- [ ] Énumérer **tous** les chemins de mint/burn/crédit/débit du module ; pour chacun : autorisation (SENDER/SOURCE vérifié ?), contrepartie (débit↔crédit 1:1), conservation.
- [ ] Conversions de montant (wei↔mutez↔decimals↔ABI uint256) fidèles, pas de troncature/overflow non géré.
- [ ] Entrypoints système : qui peut les appeler ? un user peut-il atteindre un chemin réservé ?
- [ ] Catch-all `_ => CracError::Operation` (`:111`) : classe-t-il une erreur infra en revert (cf. fiche #38) ?
- [ ] `HashMap<Entrypoint,Type>` (`:20/1987/2030`) jamais itéré vers des bytes persistés (cf. #18 nondéterminisme).

## Findings confirmés
| Sév | Titre | kernel (fichier:ligne) | Scénario | Impact | Statut |
|-----|-------|------------------------|----------|--------|--------|
| _(à investiguer)_ | | | | | |

## Candidats écartés
_(vide)_

## Vecteurs de test
Property-test conservation par entrypoint système ; appel d'entrypoint réservé depuis un user ; mint/transfer ERC-20 avec montants limites.
