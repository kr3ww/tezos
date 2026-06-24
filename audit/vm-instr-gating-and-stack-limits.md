# 07 — Gating d'instructions (NEVER/FAILWITH/dépréciées) & limites de pile

> **Domaine** mir-vs-proto · **Sévérité max** 🟡 · **Axes** A10, A11 · **Statut** ✅ OPUS — 1 🟡 NOUVEAU (type_size 2001 non imposé) ; 10 réfutés — workflow `wm3199xfx`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier la disponibilité/refus des instructions (dépréciées, NEVER, FAILWITH) et les limites de profondeur/taille (DIP/DUP/DIG/DUG/DROP n, profondeur de valeurs, gros littéraux).

## Invariant à prouver
Même ensemble d'instructions acceptées, mêmes limites de pile/profondeur appliquées au typecheck.

## Modèle de menace
Une instruction disponible d'un seul côté, ou une limite divergente, = script accepté ici / rejeté là → split de validité.

## Zones de code
- **L1** : `michelson_v1_primitives.ml` (enum prim + namespace), `script_ir_translator.ml` (deprecated set, parse_instr IDip/IDrop/IDig).
- **mir** : `typechecker.rs` (mapping prim→instruction, overloads Dip/Drop/Dig/Dug), `parser.rs`, `interpreter.rs` (FAILWITH `ast.rs:720`).

## Checklist d'attaque
- [ ] Liste exhaustive des primitives reconnues : diff mir ⟷ `michelson_v1_primitives.ml`.
- [ ] Instructions dépréciées (CREATE_ACCOUNT, STEPS_TO_QUOTA, ancien SUB mutez vs SUB_MUTEZ) : mir rejette ce que L1 rejette, n'autorise pas une instruction retirée.
- [ ] NEVER : type non habité, accepté au typecheck, valeur impossible à construire.
- [ ] FAILWITH : polymorphe, vide la pile ; type de l'argument non contraint divergemment.
- [ ] DIP/DROP/DIG/DUG n : même `n` max ; DUP n requiert type duplicable (refus sur ticket).
- [ ] Profondeur de valeurs imbriquées : mir a un worklist explicite (anti-stack-overflow WASM) — pas de limite de profondeur absente d'un seul côté.
- [ ] Gros littéraux (string/bytes/int) : bornes de parsing identiques.

## Findings confirmés

| Sév | Titre | L1 | mir | Input témoin | Statut |
|-----|-------|----|-----|--------------|--------|
| 🟡 | mir n'impose pas `michelson_maximum_type_size = 2001` | L1 rejette un type > 2001 symboles (`Type_too_large`) | mir accepte (borné seulement par le gas / limite Micheline 50 ko) | type à 2002+ symboles | **NOUVEAU (Linear NON TROUVÉ)** |

**Détail.** mir accepte des types plus gros que la limite L1 `maximum_type_size = 2001` → divergence d'acceptation (mir sur-ensemble de L1). Divergence d'équivalence L1 déterministe (pas de fork inter-nœuds). Même famille que la profondeur de nesting (L2-1662, classé « won't-fix / documentation » par l'équipe) → un éventuel ticket serait probablement traité de même. (NB : `L2-1672` est un stack-overflow DROP, **sans rapport**.)

## Candidats écartés
10 candidats réfutés (liste des prims, dépréciées, NEVER/FAILWITH, DIP/DROP/DUP n). Détail : transcript `wm3199xfx`.

## Vecteurs de test
script avec instruction dépréciée, DUP sur ticket, DIP n très grand, valeur pair profondément imbriquée.
