# N8 — Couverture du commitment de bloc & fidélité de replay

> **Domaine** kernel/rollup · **Sévérité max** 🔴 · **Axes** R2+R3+R4 (lentille rollup/fraud-proof) · **Statut** ✅ OPUS — 0 finding (11 réfutés) — workflow `wqnm8uh42`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier que le `state_root`/commitment publié couvre tout l'état consensus-visible, que le `BlockInProgress` se re-décode fidèlement après reboot, et que le commitment des ops Michelson est cohérent.

## Invariant à prouver
Le commitment couvre l'intégralité de l'état mutable ; deux replays du même bloc (séquenceur vs vérifieur PVM) produisent un commitment identique ; ce qui est committé == ce qui est stocké.

## Modèle de menace
- **Couverture** : le `state_root` du bloc ne commit que `/evm/eth_accounts` + `/tez/tez_accounts` + inputs blueprint — l'état mutable critique (file outbox `__outbox_queue`, `BlockInProgress`, blueprints, delayed inbox sous `/base`) est **hors couverture** → divergence silencieuse au niveau bloc (rattrapée seulement par le state_hash PVM complet — fragile).
- **Replay** : le `BlockInProgress` (17 champs alimentant `state_root`/`receipts_root`) est sérialisé RLP à chaque reboot puis re-décodé ; une frontière de reboot différente entre séquenceur et vérifieur, ou une dérive de champ au round-trip → **commitment honnête réputé invalide / malhonnête non réfutable**.
- **Ops Michelson** : `michelson_ops_commitment` ne hashe que `op.hash`, pas les résultats/effets ; `renumber_nonces` (`block_in_progress.rs:548`) **mute les ops APRÈS** leur inclusion dans le commitment (ligne 511) → incohérence hash committé vs stocké.

## Zones de code
- **kernel** : calcul `state_root`/`receipts_root` (`block.rs`/`block_in_progress.rs`), sérialisation RLP du `BlockInProgress`, `block_in_progress.rs:511/548` (`michelson_ops_commitment` puis `renumber_nonces`), `__outbox_queue`, `block_in_progress.rs` (17 champs).

## Checklist d'attaque
- [ ] Quels paths entrent dans le commitment de bloc vs l'état mutable réel ? Lister les exclusions (outbox queue, BIP, blueprints, delayed inbox).
- [ ] `BlockInProgress` RLP round-trip : tous les 17 champs déterministes ? Frontière de reboot identique séquenceur/PVM ?
- [ ] `renumber_nonces` après `michelson_ops_commitment` : le hash committé reflète-t-il les nonces finaux ? Incohérence committé/stocké ?
- [ ] `michelson_ops_commitment` ne hashe que `op.hash` : suffit-il (résultats/effets non couverts) ?

## Findings confirmés
| Sév | Titre | kernel (fichier:ligne) | Scénario | Impact | Statut |
|-----|-------|------------------------|----------|--------|--------|
**Aucun.** 11 candidats réfutés par Opus : couverture du `state_root` (outbox queue/BIP/blueprints), round-trip RLP du `BlockInProgress`, `renumber_nonces` après commitment, couverture de `michelson_ops_commitment` — tous écartés.

## Candidats écartés
11 candidats réfutés. Détail : transcript workflow `wqnm8uh42`.

## Vecteurs de test
Reboot à différentes frontières → comparer commitment ; muter outbox queue → vérifier impact state_root ; ops Michelson avec renumber → cohérence hash.
