# G5 — Borne agrégée de croissance d'état / proof-size par bloc

> **Domaine** boundary/kernel · **Sévérité max** 🟡 (🔴 si wedge prouvable) · **Axes** gap-closing (proposé, hors vote Borda) · **Statut** ✅ OPUS — 0 finding (16 réfutés) — workflow `wm3199xfx`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.
> Interstitiel : chaque fiche couvre une tranche (depth-gas = coût par appel, origination = unicité KT1 pas quantité, inbox-dos = un message, atomicity = un snapshot) mais aucune ne pose l'invariant agrégé par bloc.

## Objectif
Vérifier qu'il existe une borne prouvable sur la croissance d'état durable et la taille de preuve (proof-size) par bloc, robuste face à des écritures CRAC sous-tarifées.

## Invariant à prouver
`Σ(écritures durables d'un bloc) ≤ borne` et `proof-size(bloc) ≤ borne RPC/refutation`, indépendamment du nombre de CRACs imbriqués et du gas (potentiellement sous-facturé) consommé.

## Modèle de menace
Si les écritures durables sont sous-tarifées (facteur gas `22`, storage `L2-1316` non benchmarké, snapshots durables par hop) et **non bornées globalement**, un attaquant peut faire croître l'état / la preuve d'un bloc au point de **wedger la production de blocs ou la réfutation** = liveness (rollup bloqué).

## Zones de code
- **kernel** : `tezos_execution/src/gas.rs:25-58` (storage cost interim `TODO L2-1316`), `tezosx-constants/src/lib.rs:41` (`EVM_GAS_TO_MILLIGAS=22`), snapshots durables par hop (`michelson_journal.rs` `store_copy`), `MAX_CRAC_DEPTH`, limites de taille de bloc / proof (`kernel/src/block.rs`, refutation/DAL).

## Checklist d'attaque
- [ ] Existe-t-il une borne explicite sur le nombre/taille total d'écritures durables par bloc (au-delà du gas par opération) ?
- [ ] Snapshots durables (`store_copy` par hop CRAC) : leur empreinte cumulée est-elle bornée (profondeur × largeur) ?
- [ ] Proof-size : un bloc maximalement chargé en écritures CRAC tient-il dans la borne de preuve de réfutation ?
- [ ] Le sous-coût gas (22×, storage non benchmarké) permet-il d'acheter plus d'écritures que ce que la borne de preuve tolère ?
- [ ] Interaction avec la migration (G1) : un bloc post-upgrade migrant + CRACs.

## Findings confirmés
**Aucun.** 16 candidats réfutés par Opus : borne agrégée d'écritures durables/bloc, empreinte des snapshots durables par hop CRAC, borne de proof-size, achat d'écritures via sous-coût gas — tous écartés.

## Candidats écartés
16 candidats réfutés. Détail : transcript workflow `wm3199xfx`.

## Vecteurs de test
Bloc saturé d'écritures durables via CRACs imbriqués sous-tarifés ; mesurer empreinte storage + proof-size vs bornes.
