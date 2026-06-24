# 18 — Non-déterminisme : ordre d'itération (kernel)

> **Domaine** kernel · **Sévérité max** 🔴 · **Axes** D2 · **Statut** ✅ OPUS — 0 finding de non-déterminisme (11 réfutés) — workflows `wl1nzgjww`/`w1voyx3c2`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.
> Distinct de la fiche 03 (ordre dans la VM Michelson) : ici c'est la logique kernel hors VM.

## Objectif
Garantir qu'aucune structure non ordonnée (HashMap/HashSet) n'influe sur l'état persisté ou les receipts.

## Invariant à prouver
Tout octet persisté / tout receipt est indépendant de l'ordre d'itération des collections Rust (seed/alloc).

## Modèle de menace
Ordre d'itération HashMap (aléatoire par seed) sérialisé → state root / receipt divergent entre nœuds → **fork**.

## Zones de code
- **kernel** : `enshrined_contracts.rs:20/1987/2030`, `lib.rs:1155/1181/1190`, `mir_ctx.rs:191/247` (`HashMap<Entrypoint,Type>`), `enshrined_contracts.rs:585` (`receipts.sort_by_key(seq)`), import `BTreeMap` dans `lib.rs`.

## Checklist d'attaque
- [ ] Les `HashMap<Entrypoint,Type>` ne servent-ils QU'au typecheck (lookup) et **jamais** itérés pour produire des bytes persistés/encodés ?
- [ ] `drain_reentrant_crac_ops` `sort_by_key(seq)` : unicité des `seq` (sinon ordre dépend de l'insertion).
- [ ] Aucune `HashSet` cachée itérée vers de la sérialisation.
- [ ] Aucun flottant (`f64`), pas d'horloge (`SystemTime`), pas de `rand` — confirmer par grep exhaustif.
- [ ] Tout map persisté = `BTreeMap` (ordonné) et non `HashMap`.

## Findings confirmés
**Aucun finding de non-déterminisme.** 11 candidats réfutés : `HashMap` jamais itéré vers des bytes persistés, `sort_by_key(seq)` (seq uniques), pas de flottant/horloge/rand, maps persistés en `BTreeMap`. _(NB : la sonde `persisted-maps` a re-surfacé le finding receipt `big_map_diff` 🔵 — déjà consigné dans [bigmap-key-encoding-consistency](bigmap-key-encoding-consistency.md) (#13) / [ser-blake2b](ser-blake2b-expr-hash-chain.md) (#26), pas re-compté ici.)_

## Candidats écartés
11 candidats réfutés. Détail : transcripts `wl1nzgjww`/`w1voyx3c2`.

## Vecteurs de test
Grep `HashMap`/`HashSet`/`f64`/`SystemTime`/`rand` ; tracer chaque itération vers une écriture storage/receipt.
