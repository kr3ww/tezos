# 06 — LAMBDA / APPLY, SELF & résolution d'entrypoints

> **Domaine** mir-vs-proto · **Sévérité max** 🔴 · **Axes** A9 · **Statut** ✅ OPUS — 🟡 EMIT %default (connu L2-1664) + 🔴 APPLY dup-ticket (connu L2-1634, fiche #41) ; 4 réfutés — workflow `wm3199xfx`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier APPLY (application partielle), SELF/SELF_ADDRESS et la résolution d'entrypoints (typage + runtime) entre mir et L1.

## Invariant à prouver
Même type résultant pour APPLY, même résolution d'entrypoint (SELF/CONTRACT), mêmes refus au typecheck.

## Modèle de menace
Une résolution d'entrypoint divergente change le **routage d'un transfert** au runtime (impact cross-call, fiche 26) ; un APPLY mal typé = divergence de validité.

## Zones de code
- **L1** : `script_interpreter.ml` (IApply, ISelf), `script_typed_ir.ml` (Lam/LamRec), `entrypoint_repr.ml`.
- **mir** : `ast.rs:786` (`Closure::Apply{arg_val,...}`), `interpreter.rs` (I::Apply, Self, Lambda), `ast/michelson_address.rs:50` (`Entrypoint::from_address_str`).

## Checklist d'attaque
- [ ] APPLY : `(a*b)→c` devient `b→c`, `arg_val` capturé. Argument capturé doit être **packable** (PUSH généré) → refus sur type non packable ⟷ L1.
- [ ] SELF %ep : résout l'entrypoint, type `contract<ty_ep>` ; refus d'un entrypoint inexistant au typecheck.
- [ ] SELF vs SELF_ADDRESS (contract vs address), entrypoint `default` implicite.
- [ ] CONTRACT %ep : résolution sur adresse → `option<contract>` ; `default` implicite vs `default` explicite interdit.
- [ ] Entrypoint name rules : longueur max 31, charset, `default` réservé ⟷ `entrypoint_repr.ml`.

## Findings confirmés

| Sév | Titre | L1 | mir | Input témoin | Statut |
|-----|-------|----|-----|--------------|--------|
| 🟡 | `EMIT %default` accepté par mir, rejeté par L1 | `script_ir_translator.ml` I_EMIT → `parse_entrypoint_annot_strict` → `Unexpected_default` | `typechecker.rs` EMIT (n'applique que `check_ep_name_len`) | `EMIT %default` sur un type d'event | ⚠️ **CONNU L2-1664 (Backlog, post-mainnet)** ; voisin L2-1665 (ops + annot) |
| 🔴 | APPLY capturant un `ticket` → lambda devient duplicable → **DUP duplique le ticket** (mint) | `script_ir_translator.ml:3784` (`check_packable ~allow_contract:false`) | `typechecker.rs:3427-3442` (pas d'`ensure_prop`) | `APPLY` capture `ticket` puis `DUP`+`EXEC`×2 → 2 tickets | ⚠️ **CONNU L2-1634 (In Review)** — détail fiche [vm-pack-unpack-typing](vm-pack-unpack-typing.md) |

**Note APPLY** : le manque de `check_packable` sur le type capturé (fiche #41) a été re-confirmé ici avec un **témoin de duplication de ticket** : un lambda issu d'`APPLY(ticket)` est typé `lambda` ordinaire (duplicable), donc `DUP` puis double `EXEC` récupère **deux copies** du ticket linéaire → **mint**. Sévérité réelle 🔴 (pas seulement typecheck). Déjà tracké L2-1634 (In Review), où ce point ticket-linéarité est escaladé.

## Candidats écartés
4 candidats réfutés (closure APPLY, SELF/SELF_ADDRESS, résolution CONTRACT). Détail : transcript `wm3199xfx`.

## Vecteurs de test
APPLY avec arg non packable, SELF entrypoint inexistant, CONTRACT `default` explicite, entrypoint 32 chars.
