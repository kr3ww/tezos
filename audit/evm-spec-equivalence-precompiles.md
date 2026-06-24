# N10 — Équivalence EVM (spec, builtins, précompiles, block env)

> **Domaine** kernel/EVM · **Sévérité max** 🔴 · **Axes** E2+E4+E5+E6 (lentille EVM/revm) · **Statut** ✅ OPUS — 0 finding (17 réfutés) — workflows `wst2c6kas`/`wdhhedyk0`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous. E7 (gas-forward) est couvert par `crac-depth-gas-and-economic-arbitrage`.

## Objectif
Vérifier que le runtime revm est équivalent à l'EVM canonique sur le spec/builtins actifs, l'adressage des précompiles, et l'environnement de bloc.

## Invariant à prouver
Le `spec_id` effectif == celui pour lequel les builtins sont initialisés ; pas de collision d'adresse de précompile ; les valeurs de block env (difficulty, blob fee, gasprice) sont conformes/déterministes.

## Modèle de menace
Divergence vs EVM canonique = incompatibilité applicative + split avec les outils EVM + **split receipt** (gas/coûts).

## Zones de code
- **kernel** : `revm/src/lib.rs` (`EtherlinkPrecompiles::new()` builtins figés à `EVMVersion::default()` = OSAKA vs `read_evm_version(host)`, `set_spec`), `revm/src/precompiles/{provider,constants,table}.rs` (adressage précompiles custom hybride code+precompile à `0xff..0001/0002`, collision future Ethereum), block env (`difficulty=0`, blob fee `(0,1)` en dur — DIFFICULTY/BLOBBASEFEE), override ORIGIN/GASPRICE (coût statique 2 câblé à la main → risque split receipt).

## Checklist d'attaque
- [ ] Builtins figés OSAKA vs `spec_id` durable réel : `set_spec` appelé/garanti ? Sinon précompiles/opcodes du mauvais spec.
- [ ] Adressage précompiles custom `0xff..0001/0002` : collision avec un futur précompile Ethereum ? dispatch hybride code+precompile cohérent ?
- [ ] `difficulty=0` / blob fee `(0,1)` en dur : conforme (post-merge DIFFICULTY=PREVRANDAO) ? déterministe ?
- [ ] ORIGIN/GASPRICE override coût statique 2 : conforme au gas schedule → sinon split receipt.
- [ ] CREATE/CREATE2 dérivation d'adresse, SELFDESTRUCT (sémantique post-Cancun), nonce.
- [ ] Block env (`base_fee`, `chain_id`, `block_number`, `timestamp`) déterministes (cf. `base_fee=0` fiches simulation/depth-gas).

## Findings confirmés
**Aucun.** 17 candidats réfutés par Opus : builtins figés vs spec durable (`set_spec` garanti), adressage des précompiles custom (`0xff..0001/0002`, pas de collision), block env câblé (difficulty/blob fee/ORIGIN-GASPRICE conformes), CREATE/CREATE2/SELFDESTRUCT — tous écartés.

## Candidats écartés
17 candidats réfutés. Détail : transcripts workflows `wst2c6kas`/`wdhhedyk0`.

## Vecteurs de test
Vecteurs Ethereum par spec ; tx touchant un précompile à un spec où il n'existe pas ; DIFFICULTY/BLOBBASEFEE ; CREATE2 address.
