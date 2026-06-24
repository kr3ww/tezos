# N6 — Forced inclusion / anti-censure & timeout du delayed inbox

> **Domaine** boundary/kernel · **Sévérité max** 🔴 · **Axes** S1 (lentille séquenceur) · **Statut** ✅ OPUS — 0 finding (14 réfutés, dont le lead `now−timestamp` wrap) — workflow `wmqmyak3c`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier que le mécanisme de forced-inclusion par timeout (résistance à la censure du séquenceur) est robuste, et que son arithmétique de timeout ne wrappe pas (overflow-checks OFF en release).

## Invariant à prouver
Une tx mise dans le delayed inbox est forcément incluse après un timeout borné et correct ; le calcul du timeout ne peut ni wrapper, ni déclencher un flush prématuré qui jette des blueprints valides.

## Modèle de menace
`first_if_timed_out` fait deux soustractions **non bornées** : `now.as_u64() − timestamp.as_u64() >= timeout` et `current_level − level >= min_levels` (`delayed_inbox.rs:317-318`). Le profil release **n'active pas `overflow-checks`** (`Cargo.toml:153-156`) → si `now < timestamp` (timestamps L1 non strictement monotones entre rounds/reorg — d'où le `std::cmp::max` ailleurs), la soustraction **wrappe vers ~u64::MAX** et passe trivialement la garde → **flush forcé prématuré + `clear_all_blueprints`** (jette les blueprints séquenceur valides). À l'inverse, un timeout jamais atteint = **censure = gel des fonds**.

## Zones de code
- **kernel** : `kernel/src/delayed_inbox.rs:317-318` (`first_if_timed_out`, soustractions non bornées), `Cargo.toml:153-156` (release sans `overflow-checks`), `clear_all_blueprints`, gestion timestamp (`std::cmp::max` ailleurs), `stage_one.rs`.

## Checklist d'attaque
- [ ] `now − timestamp` et `current_level − level` : protégées par `checked_sub`/`saturating_sub` ? Sinon wrap → flush prématuré.
- [ ] Timestamps L1 non monotones (reorg/rounds) : peut-on forcer `now < timestamp` ?
- [ ] `clear_all_blueprints` au flush : jette-t-il des blueprints séquenceur légitimes en attente ?
- [ ] Censure : un séquenceur qui ignore une tx → forced-inclusion garantie après timeout borné ? Le timeout peut-il être repoussé indéfiniment (gel) ?
- [ ] Cohérence du timeout (niveaux + temps) entre kernel et EVM node.

## Findings confirmés
**Aucun.** 14 candidats réfutés par Opus — **y compris le lead `now − timestamp` (overflow-checks OFF)** : la vérif sur le code réel a montré que le chemin ne wrappe pas de façon exploitable (garde/invariant `now ≥ timestamp` tenu). Également écartés : monotonie des timestamps, gel par censure, perte via `clear_all_blueprints`.

## Candidats écartés
14 candidats réfutés. Détail : transcript workflow `wmqmyak3c`.

## Vecteurs de test
`now < timestamp` (reorg) → vérifier wrap ; tx censurée → vérifier inclusion forcée ; flush avec blueprints valides en attente.
