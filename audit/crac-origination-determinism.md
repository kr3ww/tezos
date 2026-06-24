# 27 — Déterminisme de l'origination KT1 (CRAC)

> **Domaine** boundary · **Sévérité max** 🔴 · **Axes** C9 · **Statut** ✅ OPUS — 0 finding (12 réfutés) — workflow `wst2c6kas`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Garantir que les KT1 enfants créés via inbound-CRAC `CREATE_CONTRACT` sont déterministes et sans collision (sinon écrasement de contrat = vol).

## Invariant à prouver
`KT1 = digest_160(operation_hash[32] || index[4])` unique pour toute (op, index) ; déterministe cross-nœud ; pas de réutilisation d'index brûlé.

## Modèle de menace
Collision KT1 = écrasement de code/storage/balance d'un contrat existant.

## Zones de code
- **kernel** : `michelson_journal.rs:148` (`digest_160(op_hash || index)`), `:165` (`Default` impl op_hash zéro, « not safe for production »), `:418` (rollback `origination_index`), `lib.rs:835` (`origination_index` persisté), `tezosx_journal.rs:313` (TODO L2-1440 seed synthétique), `:320` (`synthetic_operation_hash`), `tezos_execution/src/lib.rs` (`originate_contract`).
- **L1** : `origination_nonce.ml`, `contract_repr.ml` (`originated_contract`).

## Checklist d'attaque
- [ ] Unicité conjointe : op_hash distinct par op synthétique + index monotone.
- [ ] `origination_index` rollback sur revert : index libéré puis réutilisé → KT1 déjà observé/écrit ?
- [ ] `Default`/`mock` (op_hash zéro) : aucun chemin de prod ne l'atteint (tests/simulation seulement) ?
- [ ] Simulation (`eth_call`, deposits synthétisés) : peut-elle écrire un KT1 durable avec seed zéro ?
- [ ] Univers de nonces Tezos-originated vs CRAC disjoints (pas de KT1 partagé) — TODO L2-1440.

## Findings confirmés
**Aucun.** 12 candidats réfutés par Opus : unicité du KT1 enfant (op_hash distinct + index monotone), réutilisation d'index après revert, seed mock/zéro (`Default` non atteignable hors test/simulation), disjonction des nonces CRAC vs Tezos-natifs — tous écartés.

## Candidats écartés
12 candidats réfutés. Détail : transcript workflow `wst2c6kas`.

## Vecteurs de test
Golden vectors KT1 ; CRAC originant puis revert puis ré-origination ; énumération des call-sites Default/mock.
