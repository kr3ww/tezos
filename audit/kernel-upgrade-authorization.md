# N3 — Autorisation d'upgrade kernel & chemins admin (steal-all)

> **Domaine** boundary/governance · **Sévérité max** 🔴 · **Axes** Gov2+Gov3+Gov4 (lentille gouvernance) · **Statut** ✅ OPUS — 0 finding nouveau (15 réfutés ; seqkey-replay déjà connu #25/L2-1359) — workflow `wt5inbo7w`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous. Complète `kernel-storage-migration-upgrade` (G1, mécanique de migration) par l'angle **autorisation**.

## Objectif
Vérifier que pousser un nouveau kernel ou modifier la config/le séquenceur est strictement autorisé (gouvernance L1) et qu'aucun chemin privilégié n'ouvre un backdoor.

## Invariant à prouver
Seul le détenteur de la clé de gouvernance L1 légitime peut déclencher un upgrade kernel / sequencer-update ; le préimage révélé correspond à un hash autorisé ; aucun rôle ne cumule des pouvoirs au-delà de son périmètre.

## Modèle de menace
Un upgrade kernel non autorisé = **steal-all / backdoor total**. Une réinterprétation silencieuse de payload ou un fallback ouvrant l'autorisation = prise de contrôle.

## Zones de code
- **kernel** : `kernel/src/upgrade.rs:119-144` (reveal préimage **sans validation d'un hash whitelisté** côté kernel ?), `parsing.rs:903-916` (payload admin mal décodé en KernelUpgrade → réinterprété en SequencerUpgrade), `parsing.rs:781-784` (tag externe `0xff` `force_kernel_upgrade` déclenchable par n'importe qui, borné 24 h), `configuration.rs:294-297` (défaut `delayed_bridge` de **test codé en dur**), fallback Proxy silencieux sur erreur DelayedInbox, rôles `admin`/governance (`contains()`).

## Checklist d'attaque
- [ ] L'upgrade valide-t-il que le hash du kernel révélé est whitelisté/gouverné, ou reveal-t-il n'importe quel préimage ?
- [ ] Rôle `admin` : peut-il pousser **à la fois** kernel upgrade ET sequencer update (cumul de pouvoir) ?
- [ ] Payload admin malformé → réinterprété silencieusement en un autre type d'upgrade (`parsing.rs:903`) ?
- [ ] Tag `0xff` `force_kernel_upgrade` : conditions exactes ; un upgrade obsolète jamais nettoyé reste-t-il déclenchable ?
- [ ] Défaut `delayed_bridge` de test (`configuration.rs:294`) : atteignable en prod → fallback d'autorisation ouvert ?
- [ ] Fallback Proxy silencieux sur erreur : ouvre-t-il un chemin non gouverné ?
- [ ] Rôle `None` → `contains()` ferme le chemin (bon défaut) : vérifier qu'aucun chemin ne contourne.

## Findings confirmés
**Aucun nouveau.** 15 candidats réfutés par Opus : autorisation d'upgrade (reveal du préimage gouverné), réinterprétation de payload admin, tag `0xff` force_kernel_upgrade (borné 24h + déjà autorisé), cumul de rôle / fallback (`contains()` ferme le chemin si rôle None), défaut `delayed_bridge` de test (non atteignable en prod). _(NB : la rotation de clé séquenceur rejouable est déjà tracée → [sequencer-key-rotation-replay](sequencer-key-rotation-replay.md) #25, connue L2-1359 ; non re-comptée.)_

## Candidats écartés
15 candidats réfutés. Détail : transcript workflow `wt5inbo7w`.

## Vecteurs de test
Upgrade avec hash non whitelisté ; payload admin malformé ; `0xff` depuis adresse arbitraire ; déclenchement avec config par défaut de test.
