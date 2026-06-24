# 03 — Ordre total COMPARE & ordre d'itération (= state root)

> **Domaine** mir-vs-proto · **Sévérité max** 🔴 · **Axes** A3, A4, A13 · **Statut** ✅ OPUS + bisim — **1 🔴 (COMPARE signature, CONNU L2-1640 In Review)** ; reste sain — workflows `wmqmyak3c`/`wpmemhq1j`, maj 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Garantir que l'ordre total de `COMPARE` est byte-exact (il fonde l'ordre des clés SET/MAP/BIG_MAP), que l'ordre d'itération ITER/MAP coïncide, et qu'aucune comparaison incomparable n'est atteignable (panic vs erreur déterministe).

## Invariant à prouver
Pour les mêmes valeurs, le tri / l'itération produisent **la même séquence**, ou échouent identiquement. L'ordre des clés = ordre d'encodage des maps = state root.

## Modèle de menace
Ordre divergent → itération divergente (side-effects, ops émises) → **state root L2 différent (split silencieux)**. Panic mir sur incomparable = arrêt non déterministe là où L1 a un résultat.

## Zones de code
- **L1** : `script_comparable.ml:31` (`compare_address` : destination puis entrypoint), `:56` (`Signature.Public_key.compare`), `:63-79` (Or/Option/Pair lexico), `script_interpreter.ml:774/791` (ISet_iter/IMap_iter), `script_map.ml`/`script_set.ml`/`script_big_map.ml`.
- **mir** : `ast/michelson_address.rs:18` (`derive(Ord)` ordre des champs), `ast/comparable.rs:55-104` (`Ord`, `partial_cmp().unwrap()`), `interpreter.rs:1411` (MapMap `into_iter`), Iter Set/Map (BTree `into_iter`).

## Checklist d'attaque
- [ ] **Address** : L1 compare destination PUIS entrypoint. mir `derive(Ord)` dépend de l'ordre des champs `{hash, entrypoint}` ET de l'`Ord` de `Destination` (tags tz1/tz2/tz3/KT1). Vérifier l'égalité byte-à-byte du tag-ordering.
- [ ] **Key/Signature/KeyHash/ChainId** : ordre des schémas (Ed25519 < Secp < P256 < BLS) — `Ord` Rust ⟷ `*.compare` L1.
- [ ] Or (`Left<Right`), Option (`None<Some`), Pair (lexico gauche→droite), Int/Nat/Timestamp (Z), Bytes/String (octets, cas vide).
- [ ] ITER set / ITER map : ordre **croissant des clés**. MAP map : **préserve la clé**, mappe la valeur. ITER/MAP list : ordre tête→queue (pas de `rev` parasite ; vérifier `lefts.into_iter().rev()` `interpreter.rs:2470`).
- [ ] GET/MEM/UPDATE sur map/big_map via `Ord` : cohérence avec l'ordre de construction (clé « présente » selon un ordre, « absente » selon l'autre = bug).
- [ ] **Panic-safety** : `Ord::cmp` mir = `partial_cmp().unwrap()` (`comparable.rs:104`) — peut paniquer sur incomparables (`ast.rs:713`). Prouver que l'invariant typecheck rend ce cas inatteignable (sinon DoS/crash ≠ erreur déterministe L1). Listes vides de types différents comparées égales (`ast.rs:711`) — ne peut pas entrer dans une clé.

## Findings confirmés
| Sév | Titre | L1 | mir | Input témoin | Statut |
|-----|-------|----|-----|--------------|--------|
⚠️ **CORRECTION 2026-06-19** — la passe initiale (« 0 finding ») était **erronée pour le type `signature`**. La bisimulation sémantique profonde (`wpmemhq1j`) a trouvé :

| Sév | Titre | mir | L1 | Statut |
|-----|-------|-----|----|--------|
| 🔴 | **`COMPARE` sur `signature` ordonne par tag de variante puis octets, vs L1 octets bruts seuls** | `sdk/rust/crypto/src/signature.rs:26-34` (`derive(Ord)` enum, tag-first) via `ast/comparable.rs:56`, `interpreter.rs:2483` | `signature_v3.ml:657-663` (`Bytes.compare (to_bytes a) (to_bytes b)`, sans tag) | ⚠️ **CONNU L2-1640 (In Review)** |

**F1 🔴.** Deux conséquences : (a) **signe de COMPARE opposé** sur schémas différents ; (b) `Ed25519(X)` et `Unknown(X)` de **mêmes octets bruts** (ex. via UNPACK/PUSH bytes) → **L1 égal (0), MIR différent (-1)**. → SET/MAP/BIG_MAP keyé sur `signature` : ordre **et déduplication** des clés divergent → **état storage divergent kernel(MIR) vs L1** = rupture d'équivalence consensus, atteignable par un contrat non privilégié, **sans dépendance BLS ni gas**. `key`/`key_hash` ne sont **pas** affectés (tag-aware des deux côtés → c'est l'erreur de la passe initiale qui les avait assimilés). **Linear : CONNU = L2-1640 (In Review**, fix = aligner sur l'ordre raw-byte de L1 ; voisines L2-1648 littéraux signature, L2-1647 littéraux key).

**Le reste vérifié sain** : ordre des adresses, key/key_hash, ordre d'itération ITER/MAP, panic incomparable — réfutés (6 candidats de la passe initiale).

## Candidats écartés
6 candidats réfutés. Détail : transcripts `wmqmyak3c`/`wolmwujcf`.

## Vecteurs de test
maps/sets avec clés address (KT1 vs tz1), clés key multi-schémas, pairs imbriqués ; ITER avec accumulateur observable de l'ordre.
