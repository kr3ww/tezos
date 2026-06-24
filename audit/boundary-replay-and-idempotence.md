# 31 — Replay & idempotence

> **Domaine** boundary · **Sévérité max** 🔴 · **Axes** E3 · **Statut** ✅ OPUS — 0 finding (18 réfutés) — workflow `wmqmyak3c`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Garantir qu'une même intention ne peut être appliquée deux fois — replay cross-runtime, double-injection inbox, ré-exécution après crash.

## Invariant à prouver
Toute opération est appliquée au plus une fois ; une ré-exécution (reboot, retry) ne duplique ni ne saute aucun effet.

## Modèle de menace
Double-spend si counter/nonce contournable sur le chemin synthétique CRAC.

## Zones de code
- **kernel** : `tezos_execution/src/validate.rs:34` (`check_and_increment_counter`, ops natives), `tezosx-tezos-runtime/src/lib.rs:265` (`build_crac_receipt`, `counter:Narith(0)`, `source:null_pkh`), `tezosx_journal.rs:391` (`verify_crac_id` « debug check »), `:320` (`synthetic_operation_hash`), `tezosx-interfaces/src/lib.rs:62/83` (`ensure_alias` « idempotently »), `kernel/src/delayed_inbox.rs`, `stage_one.rs`, `block_in_progress.rs`.

## Checklist d'attaque
- [ ] Ops CRAC synthétiques (`counter:0`, `null_pkh`) **ne passent pas** par le counter check → qu'est-ce qui empêche leur rejeu ? Protection reposant uniquement sur le nonce EVM d'origine ? Et si origine Michelson-native (ré-entrant) ?
- [ ] `CracId = (origin_runtime, tx_index)` : `tx_index` unique par bloc seulement ? Deux blocs réutilisent `tx_index=0` → collision CracId (seed OK via chain_id+block, mais CracId lui-même se répète) → impact verify_crac_id/receipts.
- [ ] `verify_crac_id` n'est qu'un consistency check — un CracId rejoué/forgé est-il rejeté en validation dure quelque part ?
- [ ] `ensure_alias` idempotent : crash entre deploy forwarder et écriture classification → état cohérent ?
- [ ] Replay inbox : message L1 dupliqué (même level/contenu) dédupliqué ? Deposit rejoué = double crédit ?
- [ ] Ré-exécution partielle après reboot (`block_in_progress.rs`) : reprise sans rejouer ni sauter des tx appliquées ?

## Findings confirmés
**Aucun.** 18 candidats réfutés par Opus : rejeu des ops CRAC synthétiques (counter:0/null_pkh), unicité de CracId, dédup des messages inbox / deposits, ré-exécution après reboot mi-bloc, idempotence de `ensure_alias` — tous écartés.

## Candidats écartés
18 candidats réfutés. Détail : transcript workflow `wmqmyak3c`.

## Vecteurs de test
Rejeu d'un CRAC synthétique ; deposit inbox dupliqué ; reboot kernel mid-bloc ; CracId réutilisé entre deux blocs.
