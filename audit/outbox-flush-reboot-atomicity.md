# N1 — Atomicité outbox vs reboot PVM (double-claim retrait)

> **Domaine** kernel/rollup · **Sévérité max** 🔴 · **Axes** R1 (lentille rollup/fraud-proof) · **Statut** ✅ OPUS — 0 finding (15 réfutés) — workflow `wp2utzn2v`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous. Complète `outbox-withdrawal-l2-to-l1` (production côté L2) par l'angle **reboot/ticks**.

## Objectif
Vérifier que l'écriture des messages outbox (`write_output`, action PVM irréversible) et la mise à jour de la file/méta sont atomiques face à un reboot par épuisement de ticks.

## Invariant à prouver
`write_output → store_delete(queue) → save_meta` est atomique ou idempotent : un reboot entre les étapes ne re-produit pas un message déjà écrit.

## Modèle de menace
`write_output` est irréversible (le message part vers L1). Si le kernel reboot (ticks) après `write_output` mais avant `store_delete`, le message est ré-écrit au reboot → **double-claim du retrait sur L1** (la déduplication L1 ne porte que sur `(outbox_level, message_index)`). Le SDK documente explicitement cet interdit (`outbox.rs:188-193`).

## Zones de code
- **kernel** : `flush_queue`/`write_output` appelés depuis `promote_block` (hors garde de ticks), `__outbox_queue` storage, `save_meta`, kernel SDK `outbox.rs:188-193`.
- **réf** : sémantique outbox L1 `src/proto_alpha/lib_protocol/sc_rollup_outbox_*`.

## Checklist d'attaque
- [ ] `flush_queue` est-il appelé sous une garde de ticks / dans une frontière de reboot sûre ?
- [ ] Ordre `write_output` vs `store_delete(queue)` vs `save_meta` : que ré-exécute le reboot ?
- [ ] Le `message_index`/`outbox_level` est-il avancé **avant** ou **après** `write_output` ? (avancé après = ré-émission au même index = dédup L1 masque… ou pas).
- [ ] Idempotence : ré-exécuter `flush_queue` sur la même file produit-il les mêmes outputs sans doublon ?
- [ ] Borne : la file outbox d'un bloc peut-elle dépasser le budget de ticks → flush partiel ?

## Findings confirmés
**Aucun.** 15 candidats réfutés par Opus : atomicité de l'ordre `write_output`→`store_delete`→`save_meta`, budget de ticks pendant le flush, timing de l'index de message, idempotence au reboot — tous écartés. Pas de double-claim atteignable via ce chemin.

## Candidats écartés
15 candidats réfutés. Détail : transcript workflow `wp2utzn2v`.

## Vecteurs de test
Reboot forcé (ticks) entre `write_output` et `store_delete` ; file outbox volumineuse ; replay PVM du bloc.
