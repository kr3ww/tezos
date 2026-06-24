# 04 — Typage : comparabilité, well-formedness, annotations

> **Domaine** mir-vs-proto · **Sévérité max** 🔴 · **Axes** A7, A12 · **Statut** ✅ OPUS — 1 obs 🔵 NOUVELLE (annot sur Elt) ; APPLY re-surfacé (connu L2-1634) ; 6 réfutés — workflow `wm3199xfx`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier que les règles statiques (comparabilité, duplicabilité, passabilité, well-formedness des types, gestion des annotations) acceptent/rejettent **exactement** les mêmes scripts que L1.

## Invariant à prouver
`mir.typecheck(script)` réussit ⟺ `proto.typecheck(script)` réussit (et même type inféré modulo annotations).

## Modèle de menace
Accepter un script que L1 rejette (ou l'inverse) = **divergence de validité** → un nœud applique, l'autre refuse → split.

## Zones de code
- **L1** : `script_typed_ir.ml` (flags dupable/comparable), `script_ir_translator.ml` (`parse_comparable_ty`, well_formed, `parse_data` set/map), `script_ir_annot.ml`.
- **mir** : `typechecker.rs:88` (non-Elt), `:92` (`ElementsNotSorted`), `:96` (`DuplicateElements`), `:129` (ticket), `:233` (`ComparisonOfIncomparable`), `ast/comparable.rs`, `ast/annotations.rs`.

## Checklist d'attaque
- [ ] Comparabilité : table des types comparables (interdire big_map, list, set, map, ticket, operation, lambda, contract en position comparable) ⟷ L1.
- [ ] Clés de set/map/big_map doivent être comparables ; refus sur clé non comparable.
- [ ] Littéraux map/set/big_map : **tri** ET **unicité** vérifiés au typecheck (`ElementsNotSorted` + `DuplicateElements`) ⟷ L1, avec le **même ordre** (cf. fiche 03).
- [ ] big_map valeur contenant un big_map → interdit ; ticket non duplicable (DUP interdit), operation/contract non packables/storables/comparables.
- [ ] Profondeur/taille de type max (well-formedness) — limite de nesting éventuelle.
- [ ] **Annotations** : égalité de type **modulo annotations** ; field annots (CAR/CDR/GET %field) résolus identiquement ; rejet des conflits ; charset/longueur des annots (`ast/annotations.rs` ⟷ `script_ir_annot.ml`) ; UNPAIR/PAIR n propagation.

## Findings confirmés

| Sév | Titre | L1 | mir | Input témoin | Statut |
|-----|-------|----|-----|--------------|--------|
| 🔵 | Annotations sur `Elt` (map/big_map littéraux) acceptées par mir, rejetées par L1 (non-legacy) | `script_ir_translator.ml:2131-2135` (`error_unexpected_annot`) | `typechecker.rs:3967` (`expect_elt`, annot ignorée via `_`) | `{ Elt %foo 1 2 }` : `map int int` | **NOUVEAU (Linear NON TROUVÉ ; analogue L2-1376 *Done*)** |

**Obs 🔵.** Purement syntaxique : l'annotation est ignorée des deux côtés, la valeur typée est **identique** ; seule l'acceptation diffère (mir plus permissif). Pas d'effet économique ni de corruption d'état (un script rejeté par L1 n'atteint jamais l'état committé). Même classe que les divergences d'annotations déjà connues (L2-1376, L2-1664/1665).

_(NB : la sonde `ticket-bigmap-constraints` a re-surfacé le finding **APPLY check_packable** → connu L2-1634, détaillé fiches [vm-pack-unpack-typing](vm-pack-unpack-typing.md) (#41) et [vm-lambda-apply-self-entrypoints](vm-lambda-apply-self-entrypoints.md) (#47, angle dup-ticket 🔴). Les contraintes de ticket (linéarité/non-forge) sont par ailleurs **correctement enforced** des deux côtés.)_

## Candidats écartés
6 candidats réfutés (table de comparabilité, tri/dedup map/set, big_map/operation/contract, annotations de type). Détail : transcript `wm3199xfx`.

## Vecteurs de test
map littéral non trié, doublon de clé, big_map imbriqué, DUP sur ticket, types égaux à annotations différentes.
