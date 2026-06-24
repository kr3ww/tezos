# 02 — Bornes : LSL/LSR & SLICE/CONCAT

> **Domaine** mir-vs-proto · **Sévérité max** 🔴 · **Axes** A2, A5 · **Statut** ✅ OPUS — 0 finding (7 réfutés ; bornes conformes proto_023) — workflow `wt5inbo7w`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier les bornes et cas limites des décalages (LSL/LSR nat & bytes) et de l'indexation (SLICE, CONCAT) entre mir et L1.

## Invariant à prouver
Mêmes bornes d'acceptation (frontière exacte), mêmes résultats, mêmes `None` aux dépassements.

## Modèle de menace
Une borne off-by-one (ex. SLICE `offset==len`) ou un `None` vs erreur divergent change le résultat → split.

## Zones de code
- **L1** : `script_int.ml:98` (`shift_left`, `>256 ⇒ None`), `script_interpreter.ml:947` (`ILsr_bytes`), `:894-906` (`ISlice_string`, garde `offset < s_length`), `IConcat_string_pair`.
- **mir** : `interpreter.rs:2048` (`Lsl::Nat`, `>256u16 ⇒ Overflow`), `:2107` (LSR bytes, clamp `byte_shifts` à `o1.len()`), `:2511` (`Concat::TwoStrings`), overload `I::Slice`.

## Checklist d'attaque
- [ ] LSL/LSR nat : L1 rejette `shift > 256` (256 **autorisé**) ; mir → `Overflow` ⟷ L1 `None`. Frontière exacte `==256` coïncide ? Divergence `None`/`Overflow` ?
- [ ] LSR bytes **non borné** côté L1 (clamp à la longueur) ⟷ mir rend bytes vides, pas d'erreur.
- [ ] LSL bytes : padding bit-level (carry `byte >> (8−bit_shifts)`), ordre big-endian, allocation `o1.len()+byte_shifts(+1)`.
- [ ] Shift par nat ne tenant pas dans `usize` → `to_usize` Overflow vs borne 256 L1 qui coupe avant.
- [ ] SLICE : L1 exige `offset < s_length && offset+length <= s_length` → `offset==s_length` **rejeté** même si `length==0`. mir applique-t-il la même frontière (pas de slice vide à `offset==len`) ?
- [ ] SLICE `length=0` dans les bornes → `Some("")`. Offset/length énormes → `None` sans panic.
- [ ] SLICE string par **octets** (ASCII), pas par char Unicode.
- [ ] CONCAT pair vs list : ordre (`s1` puis `s2`, liste dans l'ordre) ; list vide → string/bytes vide.

## Findings confirmés
**Aucun.** 7 candidats réfutés par Opus : bornes LSL/LSR (frontière 256, None vs Overflow, LSR bytes non borné), bornes SLICE (offset==len rejeté, length=0, par octets), CONCAT (ordre, list vide), padding bit-level LSL/LSR bytes — tous écartés (conformes proto_023, pas d'overflow d'allocation).

## Candidats écartés
7 candidats réfutés. Détail : transcript workflow `wt5inbo7w`.

## Vecteurs de test
shift `255/256/257`, `offset==len`, `length=0`, gros offset/length, CONCAT liste vide.
