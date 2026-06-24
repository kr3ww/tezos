# 19 — Différentiel d'application d'opération vs L1 (apply.ml/validate.ml)

> **Domaine** kernel · **Sévérité max** 🔴 · **Axes** D3 · **Statut** ✅ OPUS — 0 finding (19 réfutés ; réf proto_023) — workflows `wl1nzgjww`/`w1voyx3c2`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.
> Voir aussi fiche 30 (gap d'autorisation = checks **absents**) — ici on compare le comportement des checks **présents**.

## Objectif
Différentiel comportemental de l'application des manager ops (fees, counter, reveal, signature, ordre des checks) entre le kernel et `apply.ml`/`validate.ml`.

## Invariant à prouver
Pour une même opération, le kernel l'accepte/rejette et applique ses effets exactement comme L1.

## Modèle de menace
Validité d'op divergente entre kernel et L1 = **fork**.

## Zones de code
- **kernel** : `validate.rs:34` (`check_and_increment_counter`), `:101` (`get_revealed_key`), `:122` (`check_storage_limit`, « inspired from validate.ml »), `:165` (`validate_individual_operation`), `:224` (`verify_signature(...).unwrap_or(false)`), `:328/345` (somme fees / `set_balance`), `gas.rs:92-93` (constantes `MANAGER_OPERATION=100_000`, `transaction=2_000_000` figées depuis PtSeouLo), `lib.rs:1742` (`apply_balance_changes`).
- **L1** : `validate.ml`, `apply.ml::apply_manager_operation`, `contract_storage.ml`, `contract_manager_storage.ml`.

## Checklist d'attaque
- [ ] Counter : successeur strict, classification past/future ⟷ fenêtre `counter_in_the_future` L1 (présente côté kernel ?).
- [ ] Ordre fee→counter→storage_limit ⟷ L1 ; fee débitée pendant validation puis `set_balance` global avant apply → échec d'une op du batch reverte-t-il le débit de fee ? (lien fiche 21).
- [ ] Reveal en 1ʳᵉ position seulement ⟷ L1 (reveal ailleurs ? double reveal ?).
- [ ] `verify_signature().unwrap_or(false)` : toute erreur crypto → `false` ⟷ comportement L1 ; coût gas chargé **avant** la vérif.
- [ ] `total_fees` en `Narith` (illimité) vs `required_fees: u64` — cohérence DA-fee.
- [ ] Constantes gas op figées depuis PtSeouLo → dérive si alpha change.
- [ ] Balance mutez 2^63 : `add_balance` / `new_receiver_balance` (BigUint non capé) ⟷ `Tez.(+?)` (lien fiche 22).

## Findings confirmés
**Aucun.** 19 candidats réfutés : fenêtre de counter, ordre fee/revert dans le batch, règles de reveal, `verify_signature().unwrap_or(false)`, cap mutez 2^63 — tous écartés vs `proto_023`. _(NB : la divergence de conformité « emptiable » est consignée séparément dans [boundary-authorization-gap-l1-vs-kernel](boundary-authorization-gap-l1-vs-kernel.md) #14, connue L2-563.)_

## Candidats écartés
19 candidats réfutés. Détail : transcripts `wl1nzgjww`/`w1voyx3c2`.

## Vecteurs de test
Op avec counter dans le futur, double reveal, signature invalide, batch avec échec intermédiaire.
