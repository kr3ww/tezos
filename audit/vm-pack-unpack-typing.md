# 05 — Typage de PACK / UNPACK

> **Domaine** mir-vs-proto · **Sévérité max** 🟡 (🔴 si combiné à la strictness binaire, fiche 15) · **Axes** A8 · **Statut** ✅ OPUS — 2 findings : **🔴 lambda non normalisé (NOUVEAU)** + 🟡 APPLY capture (CONNU L2-1634) ; 8 réfutés — workflows `wl1nzgjww`/`w1voyx3c2`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier les **règles de typage** de PACK/UNPACK (types autorisés, type cible UNPACK), distinct du format d'octets (fiche 14) et du coût (fiche 09).

## Invariant à prouver
Mêmes types acceptés/rejetés par PACK et UNPACK au typecheck entre mir et L1.

## Modèle de menace
Un type packable/unpackable divergent change la validité d'un script ; impact runtime via UNPACK qui réussit/échoue différemment.

## Zones de code
- **L1** : `script_ir_translator.ml` (`check_packable`, typing IPack/IUnpack).
- **mir** : `typechecker.rs` (overloads PACK/UNPACK), `interpreter.rs` (Pack/Unpack).

## Checklist d'attaque
- [ ] Types **non packables** : operation, big_map, ticket(?), contract → rejet PACK des deux côtés.
- [ ] UNPACK type cible → `option<ty>` ; `ty` doit être unpackable. Table des types autorisés en cible identique.
- [ ] UNPACK big_map / ticket interdit (pas de diff fraîche).
- [ ] LAMBDA packable (code) ; vérifier PACK/UNPACK lambda.
- [ ] Annotations perdues au PACK/UNPACK : type reconstruit ignore les annotations comme L1.

## Findings confirmés

| Sév | Titre | L1 | mir | Input témoin | Statut |
|-----|-------|----|-----|--------------|--------|
| 🔴 | **Code de lambda non normalisé → PACK divergent (UNPACK→PACK)** | `script_ir_translator.ml:2050-2055` + `script_ir_unparser.ml:763-792` (normalise PUSH en `Optimized` au parse) | `typechecker.rs:4866` / `ast.rs:1119` (Micheline stocké **verbatim**) | UNPACK puis PACK d'un `lambda` dont le corps a `PUSH (pair nat nat nat) (Pair 1 1 1)` → mir garde `(Pair 1 1 1)`, L1 émet `(Pair 1 (Pair 1 1))` | **NOUVEAU (Linear : NON TROUVÉ)** |
| 🟡 | APPLY n'enforce pas `check_packable(~allow_contract:false)` sur `capture_ty` | `script_ir_translator.ml:3784` | `typechecker.rs:3427-3442` (pas d'`ensure_prop`) | APPLY capturant `contract`/`ticket`/`big_map`/`operation` | ⚠️ **CONNU : L2-1634 (In Review)** |

**F1 🔴 (NOUVEAU).** mir stocke le Micheline du corps du lambda **verbatim** ; L1 normalise les littéraux `PUSH` embarqués en mode `Optimized` au parsing. → après UNPACK, le PACK produit des **octets différents** dès qu'un `PUSH` a un littéral non canonique (comb plat). Comme PACK alimente blake2b / `expr_hash` / `CHECK_SIGNATURE` / clés big_map / state hash → **divergence d'équivalence L1 déterministe** (mir ≠ L1 ; pas un fork inter-nœuds Tezos X, qui font tous tourner mir). Documenté dans `contrib/mir/DESIGN.md` (déviation de design assumée) **mais non tracké Linear** ; L2-1400 / L2-1384 (*Done*) revendiquaient la parité PACK lambda mais n'ont **pas** testé le chemin UNPACK→PACK non-normalisé.
**Fix** : normaliser le code du lambda à l'UNPACK/parse (re-unparse les littéraux PUSH en `Optimized`), comme L1.

**F2 🟡 (CONNU).** APPLY accepte une capture de type non-packable que L1 rejette → divergence de validité/typecheck. **Tracké L2-1634 (In Review**, S. Palmer ; siblings L2-1638/L2-1639 ; aspect gas L2-1643 *Todo*).

## Candidats écartés
8 candidats réfutés (types non packables PACK, type cible UNPACK, annotations). Détail : transcripts `wl1nzgjww`/`w1voyx3c2`.

## Vecteurs de test
PACK d'un type contenant operation/big_map/ticket ; UNPACK vers big_map ; PACK lambda.
