# 20 — Encodage durable storage & déterminisme du state root

> **Domaine** kernel · **Sévérité max** 🔴 · **Axes** D5 · **Statut** ✅ OPUS — 0 finding (16 réfutés) — workflow `wqnm8uh42`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.
> Dépend de la fiche 13 (zarith/Narith) et 16 (hash).

## Objectif
Vérifier que lecture/écriture du durable storage sont byte-for-byte cohérentes et compatibles `Data_encoding` OCaml, et que le state root est déterministe.

## Invariant à prouver
`read(write(x)) == x` ; encodage kernel = encodage L1 ; state root reproductible cross-nœud.

## Modèle de menace
Encodage divergent ou state root non déterministe = **fork** ; round-trip cassé = corruption silencieuse.

## Zones de code
- **kernel** : `account_storage.rs:88` (`read_optional_nom_value_bounded`, `NARITH_FIELD_MAX_BYTES`), `:100` (`set_balance`/`store_bin`), `:172` (`increment_counter`), `:201` (tag manager 0=pkh), `:231` (tag 2=pk), `:241` (`allocate`), `context.rs` (paths), `michelson_journal.rs:458` (`indexed_path` snapshots).
- **L1** : `Data_encoding` `n`/`z`, `contract_storage.ml`, layout `storage.ml`.

## Checklist d'attaque
- [ ] Encodage Narith/n_bignum : **bug connu** — flush de l'accumulateur quand le shift atteint 7 bits ; auditer pour grandes valeurs (solde proche/au-delà 2^63).
- [ ] Tags manager (0=pkh `:201`, 2=pk `:231`) cohérents avec le decode `manager()` `:176` et l'OCaml.
- [ ] Paths little-endian imposé (AGENTS.md) — vérifier les écritures d'entiers.
- [ ] `increment_counter` lit puis ré-additionne `validated_operations_count` (usize) : double comptage vs incrément individuel dans `check_and_increment_counter` ?
- [ ] Snapshots durables : `store_copy`/`store_move` produisent le même sous-arbre ; path bien isolé (ne pollue pas le state root).
- [ ] `allocate` : ordre/champs (balance=0, counter=0, manager=pkh) ⟷ L1 `allocated`.

## Findings confirmés
| Sév | Titre | L1 | kernel | Input témoin | Statut |
|-----|-------|----|--------|--------------|--------|
**Aucun.** 16 candidats réfutés par Opus : encodage Narith/n_bignum (flush 7-bit, grandes valeurs ≥2^63), tags manager (0=pkh/2=pk), double comptage de counter, endianness des paths, ordre d'`allocate` — tous écartés. State root jugé cohérent avec L1.

## Candidats écartés
16 candidats réfutés. Détail : transcript workflow `wqnm8uh42`.

## Vecteurs de test
Round-trip de soldes proches de 2^63 ; encodage Narith de grandes valeurs ; comparaison binaire avec `octez-codec`.
