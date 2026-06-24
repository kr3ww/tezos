# 01 — Arithmétique : EDIV (signe) & overflow mutez/nat/int

> **Domaine** mir-vs-proto · **Sévérité max** 🔴 · **Axes** A1, A6 · **Statut** ✅ OPUS — 0 finding (sémantique arith conforme proto_023) — workflow `wt5inbo7w`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings confirmés ci-dessous.

## Objectif
Vérifier que les opérations arithmétiques Michelson (EDIV, ADD/SUB/MUL/NEG/ABS sur mutez/nat/int) produisent quotient, reste et overflow **byte-identiques** entre mir et la référence L1, sur tous les signes et aux bornes.

## Invariant à prouver
Pour tout input, `mir.eval(instr) == proto.eval(instr)` (même valeur, même type de résultat, même `None`/erreur d'overflow).

## Modèle de menace
Un reste de signe divergent ou un overflow mutez non détecté change un résultat on-chain → **state root L2 divergent** (split) ou **création/perte de valeur**.

## Zones de code
- **L1** : `script_int.ml:74` (`ediv` via `Z.ediv_rem`), `:94` (`neg`), `script_interpreter.ml:1055` (`IEdiv_teznat`), `:1088` (`IEdiv_int`), `IAdd_tez`/`IMul_*`/`ISub` ; bornes mutez dans `tez_repr.ml`.
- **mir** : `interpreter.rs:1925` (`EDiv::IntInt`), `:1976` (`EDiv::MutezNat`), `:2014` (`Neg::Nat`), gardes `== zero` `:1866/1880/1901/1929/1980/2002`, `Add::MutezMutez`/`Mul::*` (checked i64).

## Checklist d'attaque
- [ ] EDIV int/int : reste euclidien **toujours ≥ 0**. mir reconstruit 4 branches de signe à la main → comparer chaque branche à `Z.ediv_rem`.
- [ ] EDIV int/nat : branche `remainder>0 ⇒ quotient−1, reste = x2−remainder` pour `x1<0`.
- [ ] EDIV nat/int : signe du quotient = `sign(x2)`, reste = magnitude % (toujours nat ≥ 0).
- [ ] Division par zéro : les 6 overloads doivent rendre `None` (MutezMutez, MutezNat, NatNat, IntInt, IntNat, NatInt).
- [ ] EDIV mutez/nat où `x2` ne tient pas dans i64 → mir rend `(Mutez 0, Mutez x1)` ; vérifier que L1 produit exactement `(0, x1)` et **pas** `None`.
- [ ] Type du résultat : mutez/mutez → `(nat, mutez)` ; mutez/nat → `(mutez, mutez)` ; int/\* → `(int, nat)`.
- [ ] ADD/SUB/MUL mutez : borne `2^63−1`, échec L1 (`Tez.add`) ⟷ `checked_add` mir → même borne, même type d'échec.
- [ ] SUB mutez : résultat négatif interdit (option/erreur des deux côtés).
- [ ] ADD/MUL nat/int : **pas** de borne i64 imposée par erreur côté mir (Z arbitraire).
- [ ] NEG nat → int négatif ; NEG 0 → int 0 (pas `-0`). ABS/ISNAT/INT cohérents.

## Findings confirmés
**Aucun.** Candidats réfutés par Opus : signe EDIV (4 branches mir ⟷ `Z.ediv_rem`), types de résultat + cas mutez/nat hors i64, overflow ADD/SUB/MUL mutez (`checked` ⟷ borne 2^63), NEG/ABS/ISNAT/`-0` — tous écartés. Sémantique arithmétique conforme à proto_023.

## Candidats écartés
Candidats réfutés. Détail : transcript workflow `wt5inbo7w`.

## Vecteurs de test
Inputs aux frontières de signe (`−7/2`, `7/−2`, `−7/−2`), div par zéro, mutez à `2^63−1`, nat hors i64, `NEG 0`.
