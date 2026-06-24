# 28 — Profondeur CRAC, gas cross-runtime & arbitrage économique

> **Domaine** boundary · **Sévérité max** 🔴 · **Axes** C5, D8, E6 · **Statut** ✅ OPUS — 0 finding (10 réfutés) — workflow `wypa9o05n`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.
> Dépend de la fiche 22 (conservation de valeur).

## Objectif
Vérifier la terminaison (cap de profondeur), le comportement OOG en plein cross-call, la symétrie/exactitude de la conversion de gas, et l'absence d'extraction de valeur par arbitrage gas/fee ou MEV intra-bloc.

## Invariant à prouver
`convert(A→B→A) == identité` ; aucun aller-retour ne rembourse plus de gas qu'il n'en consomme ; gas facturé en amont et symétriquement ; profondeur bornée.

## Modèle de menace
**Multiplicateur incohérent = gas gratuit/DoS** ; round-trip net positif = extraction en boucle ; 429↔500 = split ; coût storage délégué non borné = DoS du caller.

## Zones de code
- **kernel** : `tezosx-constants/src/lib.rs:41` (`EVM_GAS_TO_MILLIGAS = 22`) **vs** `enshrined_contracts.rs:1272` + tests `runtime_gateway.rs` (commentaires `× 100`) ← **incohérence prioritaire**, `tezosx-types/src/lib.rs` (`gas::convert`), `runtime_gateway.rs:237` (`classify_and_charge_crac_response`), `:287/303` (`charge_delegated_storage_cost`, `mutez_to_evm_gas` overflow), `:296` (`base_fee==0` revert), `:345/424/487` (`unwrap_or(u64::MAX)`), `headers.rs` (`check_crac_depth`, `MAX_CRAC_DEPTH`), `:851` (`crac_depth = inbound+1`), `tezos_execution/src/gas.rs:25-58` (storage cost TODO L2-1316 non benchmarké), `lib.rs:382/405` (`storage_*_cost_milligas`), `lib.rs:354` (`build_crac_receipt` fee:0).

## Checklist d'attaque
- [ ] **Incohérence `EVM_GAS_TO_MILLIGAS` 22 vs 100** : sous/sur-facturation, gas gratuit cross-runtime ? (à confirmer en tout premier.)
- [ ] `convert(A→B→A)` ≠ identité (arrondi) → aller-retour rembourse plus qu'il ne consomme ?
- [ ] `unwrap_or(u64::MAX)` : consumed→MAX charge le caller au max ; l'inverse sous-charge.
- [ ] `callee_gas` lu du header de réponse : callee renvoyant consumed=0 sur succès → caller ne paie pas le travail. Header consumed honnête sur **tous** les chemins ?
- [ ] `charge_delegated_storage_cost` : callee déclare un coût mutez payé par le caller — coût négatif/zéro (réseau paie) ou énorme (DoS caller) ? Qui valide ?
- [ ] `MAX_CRAC_DEPTH` : compteur non réinitialisable/contournable (header `X-Tezos-CRAC-Depth` attaquant ?) ; profondeur × largeur des snapshots durables bornée (DoS storage) ?
- [ ] OOG asymétrique : 429 (OOG Michelson catchable) vs 5xx (abort) fabriqué par le callee → manipulation (lien fiche 25).
- [ ] `base_fee_per_gas == 0` revert : atteignable hors test (BlockEnv simulation) → divergence simulation/exécution.
- [ ] `gas.remaining()` (et non `inputs.gas_limit`) forwarded sur **tous** les chemins (un oubli = gas gratuit). **(refinement E7, lentille EVM)** : auditer spécifiquement le gas-forward des **précompiles custom** (`runtime_gateway`, `send_outbox_message`) — `inputs.gas_limit` vs `gas.remaining()` à chaque dispatch.
- [ ] Storage cost interim non benchmarké (sous-tarification/DoS) + `checked`/`saturating` sur `bytes` énorme.
- [ ] MEV : un CRAC dépend-il d'un état modifiable par une tx placée avant dans le même bloc (front-running cross-runtime) ?
- [ ] `build_crac_receipt` fee:0 : travail Michelson entièrement facturé via le gas EVM du caller, ou chemin gratuit ?
- [ ] **Solvabilité du payeur EVM après charge-back** (refinement, agent A) : le charge-back du `consumed` callee (avec `unwrap_or(u64::MAX)`) peut-il rendre le solde du payeur négatif, ou être sous-évalué → exécution gratuite ? Invariant bout-en-bout : `solde_avant ≥ gas_total_chargé` (cf. fiche crac-value-conservation).

## Findings confirmés
**Aucun.** 10 candidats réfutés par Opus : round-trip `convert` (pas de gas net positif), `unwrap_or(u64::MAX)`, coût storage délégué, gas-forward des précompiles, `base_fee==0` — tous écartés. Le lead historique « 22 vs 100 » (`EVM_GAS_TO_MILLIGAS`) reste un re-pricing intentionnel sans exploit.

## Candidats écartés
10 candidats réfutés. Détail : transcript workflow `wypa9o05n`.

## Vecteurs de test
Mesurer `convert` aller-retour ; CRAC en boucle profonde ; callee déclarant coût storage extrême ; consumed=0 ; base_fee=0 en simulation.
