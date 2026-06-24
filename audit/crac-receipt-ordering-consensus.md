# 23 — Receipts CRAC & invariants d'ordre (consensus)

> **Domaine** boundary · **Sévérité max** 🔴 · **Axes** C8, D7 · **Statut** ✅ OPUS — 0 finding (14 réfutés) — workflows `wl1nzgjww`/`w1voyx3c2`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier que les receipts CRAC (pending/failed/backtracked) reflètent fidèlement l'état appliqué et sont produits de façon déterministe cross-nœud (même artefact sérialisé partout).

## Invariant à prouver
Tous les nœuds produisent les mêmes receipts, dans le même ordre, octet-pour-octet ; aucun receipt `Applied` ne survit à un rollback d'état.

## Modèle de menace
Incohérence receipt/état ou ordre non déterministe = **split de consensus**.

## Zones de code
- **kernel** : `michelson_journal.rs:113-130` (3 listes + `seq` monotone), `:344` (`take_dispatch_result`, `pop().ok_or(NoSlot)`), `:363/404` (`external_checkpoints.pop().unwrap_or(default)`), `:425/429` (`revert_frame` `drain(receipt_count..)` + migration backtracked), `renumber_nonces`, `tezosx_journal.rs:320` (`synthetic_operation_hash`), `:391` (`verify_crac_id`), `enshrined_contracts.rs:559/585` (`drain_reentrant_crac_ops` + `sort_by_key(seq)`), `lib.rs:660` (`verify_crac_id`), `:1471` (`all_internal_succeeded = last.is_none_or(is_applied)`), `:220` (`finalize_statuses`).

## Checklist d'attaque
- [ ] `failed`/`backtracked` non sujets à revert — un receipt failed jamais ré-appliqué/dupliqué sur retry ?
- [ ] `revert_frame` migre pending→backtracked : un receipt déjà migré re-drainé par un revert imbriqué (double comptage) ? `receipt_count`/`drain` off-by-one (receipt d'un frame parent migré à tort) ?
- [ ] `renumber_nonces` : ordre `seq` reconstruit **déterministe** (indépendant de l'itération HashMap, cf. fiche 18) ?
- [ ] `synthetic_operation_hash = blake2b(crac:<chain_id>:<block>:<crac_id>)` déterministe + unique par op/bloc ; `tx_index` unique par bloc (pas de collision même runtime) ?
- [ ] `verify_crac_id` : doc dit « debug/consistency check » — appliqué en validation dure ? Un mauvais CRAC-ID force-t-il un abort de bloc (DoS) ?
- [ ] `all_internal_succeeded` ne teste que le **dernier** receipt — un échec **non terminal** suivi d'un applied passe-t-il inaperçu ?
- [ ] `take_dispatch_result` / `push_dispatch_slot` : déséquilibre push/pop → slot fantôme.
- [ ] `external_checkpoints.pop().unwrap_or(default{0,0,0})` : pop sur pile vide masque un déséquilibre begin/end.

## Findings confirmés
**Aucun.** 14 candidats réfutés : receipts `failed`/`backtracked` non revertés (rejeu), migration `revert_frame` (off-by-one), déterminisme de `renumber_nonces`, `all_internal_succeeded` (dernier receipt seulement), équilibre des slots de dispatch — tous écartés.

## Candidats écartés
14 candidats réfutés. Détail : transcripts `wl1nzgjww`/`w1voyx3c2`.

## Vecteurs de test
CRAC imbriqués avec échec intermédiaire ; revert de frame parent ; golden vectors `synthetic_operation_hash` ; deux tx du même runtime dans un bloc.
