# 17 — Panics & overflow arithmétique du kernel

> **Domaine** kernel · **Sévérité max** 🔴 · **Axes** D1 · **Statut** ✅ OPUS — 0 finding (23 réfutés ; pas de wrap/panic atteignable malgré overflow-checks OFF) — workflow `wt5inbo7w`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Recenser tout panic/overflow atteignable depuis un input (inbox/CRAC) : un panic = bloc avorté (DoS-liveness), un overflow `as`/`*`/`−` en release peut diverger entre nœuds.

## Invariant à prouver
Aucun chemin atteignable depuis un input non-fiable ne panique ni n'overflow silencieusement.

## Modèle de menace
Overflow silencieux en release sur calcul de gas/fee → divergence (split). Panic → rollup bloqué.

> ⚠️ **Re-cadrage (refinement)** : le profil **release n'active PAS `overflow-checks`** (`Cargo.toml:153-156`). Donc les soustractions/multiplications brutes **ne paniquent pas en prod — elles wrappent silencieusement**. Cela transforme la majorité des items ci-dessous de « panic = liveness » en **« wrap silencieux = corruption / mint déterministe »** (sévérité ↑). Chaque `a - b` / `a * b` non `checked_`/`saturating_` sur valeur dérivée d'input est donc un candidat corruption/fonds, pas seulement DoS. (Voir aussi fiche `sequencer-forced-inclusion-censorship` : `now − timestamp` qui wrappe.)

## Zones de code
- **kernel** : `tezos_execution/src/gas.rs:220` (`current_limit − remaining`, soustraction u32 brute), `:222` (`consumed as u64`), `ethereum/src/wei.rs:33` (`base_fee * U256(mult) * U256(gas)`, `*` brut), `:36` (`.low_u64()` tronque), `enshrined_contracts.rs:927/987` (`target_budget − gas_remaining`), `mir_ctx.rs:3265` (`gas_before − milligas().unwrap()`), `:480` (`unreachable!`), `account_storage.rs:452/605/681/728` (`len() as u64`), `mir_ctx.rs:2225/2378/2682/2701` (`as i64`).

## Checklist d'attaque
- [ ] Soustractions `u32`/`u64` brutes sur gas — invariant `remaining <= current_limit` garanti ? (L1 sature, le kernel soustrait brut.)
- [ ] `wei.rs` : `*` sur U256 (panic overflow) sur inputs (base_fee, gas) du flux ; `.low_u64()` tronque si mutez > u64.
- [ ] `unwrap()` sur `milligas()` après OOG.
- [ ] Casts `usize→i64` / `as u64` : signe franchi, valeur négative dérivée d'une taille ?
- [ ] Recensement `unwrap()/expect()/panic!/unreachable!/[]` hors `#[cfg(test)]` (prod quasi propre : reste `mir_ctx.rs:480`).
- [ ] Arithmétique `+ - *` hors `checked_/saturating_` sur valeurs dérivées d'input.

## Findings confirmés
**Aucun.** 23 candidats réfutés par Opus : soustractions gas brutes (`gas.rs:220` — invariant `remaining ≤ current_limit` tenu), `U256 *` / `.low_u64()` (`wei.rs`), casts `as u64/i64/usize`, `unwrap/expect/panic/unreachable` hors test, arithmétique `+-*` non checked sur valeurs d'input — tous écartés (pas de wrap silencieux ni de panic atteignable depuis un input). Malgré `overflow-checks` OFF en release, aucun chemin exploitable confirmé.

## Candidats écartés
23 candidats réfutés. Détail : transcript workflow `wt5inbo7w`.

## Vecteurs de test
Grep `unwrap/expect/panic/unreachable`, `as (u64|i64|usize)`, `[idx]`, `+`/`-`/`*` non checked sur chemins input ; puis inputs aux bornes.
