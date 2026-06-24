# G4 — Cohérence d'encodage des clés big_map (storage-key vs receipt-diff)

> **Domaine** kernel/mir-vs-proto · **Sévérité max** 🔴 · **Axes** gap-closing (proposé, hors vote Borda) · **Statut** ✅ OPUS — **2 findings : 1 🔴 NOUVEAU (non tracké Linear) + 1 🟡 historique/corrigé** (workflow `wx2asty1p`/`wp2utzn2v`, 2026-06-18 ; 8 réfutés). ⚠️ **ÉLARGI 2026-06-19** : la portée initiale (« seul le receipt diverge, storage OK ») était **sous-estimée** — voir « Élargissement ».
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.
> Complète les fiches `ser-pack-canonical-bytes-and-cost` (14) et `ser-blake2b-expr-hash-chain` (16) qui n'auditent que le chemin hash de storage, pas l'encodage du receipt big_map_diff.

## Objectif
Vérifier que les **deux** encodages consensus-visibles d'une même clé big_map coïncident avec L1 : (a) la clé de **storage durable** = `digest_256(encode_for_pack(key))` (préfixe `0x05` + blake2b), et (b) la clé du **receipt big_map_diff** = Micheline brut **sans** `0x05`.

## Invariant à prouver
Pour toute clé big_map : encodage storage mir = encodage storage L1 (→ même path durable / state root) ET encodage receipt-diff mir = encodage receipt-diff L1 (→ même receipt). Les deux représentations sont cohérentes entre elles.

## Modèle de menace
Un encodage de clé divergent côté storage = **clés persistées au mauvais path → state root divergent (fork)**. Un encodage divergent côté receipt big_map_diff = **receipt divergent (fork)**. Deux chemins distincts, deux risques de corruption.

## Zones de code
- **mir/kernel** : `tezos_execution/src/mir_ctx.rs:1023` (clé storage = `digest_256(encode_for_pack(key))`, avec `0x05`), `:1324-1325` (clé receipt big_map_diff = Micheline brut, **sans** `0x05`), `:1282-1298` (décodage des valeurs big_map persistées).
- **L1** : `script_big_map.ml`, `apply_internal_results.ml` (format du big_map_diff), `script_expr_hash.ml`, `script_ir_translator.ml` (hash de clé).

## Checklist d'attaque
- [ ] Clé storage : `encode_for_pack` produit-il les mêmes octets (avec `0x05`) que le PACK L1 avant blake2b (cf. fiche 14/16) ?
- [ ] Clé receipt big_map_diff : Micheline **sans** `0x05` ⟷ format L1 du big_map_diff (L1 met-il un préfixe ? optimized vs readable ?).
- [ ] Cohérence : les deux encodages dérivent-ils de la même valeur normalisée (mêmes combs, même mode) ?
- [ ] Décodage des valeurs persistées (`:1282`) : round-trip avec l'encodage d'écriture ; gestion du zarith negative-zero (cf. fiche 16/21).
- [ ] big_map temporaires vs durables : même règle d'encodage de clé.

## Findings confirmés

| Sév | Titre | mir (fichier:ligne) | L1 | Input témoin | Statut |
|-----|-------|---------------------|----|--------------|--------|
| 🔴 | Clé du receipt `big_map_diff` en `optimized_legacy` (Pairs) vs L1 `Optimized` (Seq aplati) — comb-pair arité ≥4 | `mir_ctx.rs:1322-1325` | `script_ir_translator.ml:5563` · `apply.ml:636` (mode=`Optimized`) · `script_ir_unparser.ml:352-371` | `big_map (pair int int int int) _`, clé `Pair 1 2 3 4` | CONFIRMÉ — **NOUVEAU (Linear : NON TROUVÉ)** |
| 🟡 | Hash de clé big_map sans préfixe `0x05` (≠ `Script_expr_hash` L1) | `kernel_farfadet_r4_su/.../mir_ctx.rs:337-341` (historique) | `script_ir_translator.ml:157-180` | RPC `big_map/{id}/{key_hash}` → not found | ✅ **RÉSOLU dans kernel_latest** (commit `7ad3b5d9a5`) |

**F1 🔴 (actuel, kernel_latest) — NOUVEAU.** Le storage path est **cohérent** (kernel et L1 hashent en `optimized_legacy` → pas de fork de state root). Mais la clé du **receipt `big_map_diff`** est encodée par le kernel en `into_micheline_optimized_legacy` (`mir_ctx.rs:1322-1325`, Pairs binaires imbriqués), alors que L1 produit le big_map_diff **on-chain** en mode `Optimized` (`apply.ml:636` → `extract_lazy_storage_diff … Optimized` → `script_ir_translator.ml:5563`), qui **aplatit** les comb-pairs d'arité ≥4 en `Seq` (`script_ir_unparser.ml:352-371`). Pour arité 2-3 les deux coïncident (d'où le caractère sournois) ; **à partir de l'arité 4** ça diverge octet-à-octet.
**Témoin** : `big_map (pair int int int int) unit`, insérer la clé `Pair 1 2 3 4` → kernel émet `Pair 1 (Pair 2 (Pair 3 4))` (Pairs imbriqués), L1 émet `{ 1; 2; 3; 4 }` (Seq). Octets différents.
**Impact** : receipt `big_map_diff` divergent de L1 → incompatibilité avec les outils/indexeurs qui attendent le format L1. **Question ouverte à trancher avec l'équipe (détermine la sévérité réelle)** : la clé du `big_map_diff` entre-t-elle dans le **commitment de consensus** du rollup (`receipts_root`/state hash — cf. fiche [block-commitment-coverage-replay](block-commitment-coverage-replay.md)) ? Si **oui** → divergence consensuelle (🔴 fork) ; si **non** (receipt purement RPC/indexer) → compat (🟡). En attendant, classé 🔴 par prudence.
**Fix proposé** : encoder la clé du receipt big_map_diff en mode `Optimized` (Seq aplati pour comb n≥4), comme L1 on-chain — pas `Optimized_legacy`. (mir n'a pas d'encodeur `Optimized` non-legacy : à ajouter.)
**Linear** : NON TROUVÉ (proche : L2-1598 *Done*, gas metering, cite `optimized_legacy` comme baseline ; L2-1400/L2-1152, parité receipts, ne couvrent pas ce point). → **finding neuf**.

**F2 🟡 (historique, corrigé).** Avant `7ad3b5d9a5`, le hash de clé big_map était calculé **sans le préfixe `0x05`** → ≠ `Script_expr_hash` L1 → les `key_hash` des receipts/RPC ne correspondaient pas (un client/indexeur calculant à la mode L1 obtient « not found »). Le kernel restait **interne-cohérent** (écrit/lit avec le même hash → pas de perte de fonds). Affecte `kernel_farfadet_r4_su` et antérieurs ; **corrigé dans `kernel_latest`** (`mir_ctx.rs:1023-1039`, `encode_for_pack`). Linear : non tracké (fix direct en code). → **Action RC (S4) : confirmer que la RC embarque `kernel_latest` (avec le fix), pas un kernel antérieur.**

## ⚠️ Élargissement (2026-06-19) — la cause racine touche bien plus que la clé du receipt

Une relecture (lentille sérialisation, workflow `wl013o95k`/fresh-lens) a montré que **mir n'a AUCUN mode `Optimized` non-legacy** : `into_micheline_optimized_legacy` (le seul encodeur de valeurs) **right-neste toujours** les Pairs, alors que L1 `Optimized` replie les comb-pairs d'arité ≥4 en `Seq`. Le code mir le documente lui-même (`contrib/mir/src/ast.rs:1172-1180`). Donc la divergence ne se limite **pas** à la clé du receipt — elle touche **tous** les champs sérialisés via ce mode, dont des chemins **durables** (≠ « storage OK » de la portée initiale) :

| Sév | Champ | mir | L1 (mode `Optimized`) |
|-----|-------|-----|----------------------|
| 🔴 | **storage de contrat** (origination/exécution) → **écrit en durable** + `storage_size`/burn | `lib.rs:1578-1581` / `:736-740` | `apply.ml:711` + `script_interpreter.ml:1882` |
| 🔴 | **valeur** du big_map_diff (pas que la clé) → durable + `lazy_storage_size_diff` | `mir_ctx.rs:1366` | `script_ir_translator.ml:5563-5571` |
| 🔴 | **paramètres d'op interne** (transfer) → rejoués comme entrée du callee (chemin d'exécution propagé) | `lib.rs:641-645` | `script_interpreter_defs.ml:585-586` |
| 🔴 | **payload EMIT** (events, consommés hors-chaîne / commitment) | `lib.rs:809-815` | `script_interpreter_defs.ml:600-601` |
| 🟡 | **capture APPLY** (constante PUSH-ée dans la closure ; recoupe #41 par un autre chemin) | `lib.rs:2032` | `script_interpreter_defs.ml:483-489` |

**Conséquence** : la portée initiale « storage/hash OK, seul le receipt diverge » est **fausse pour les combs ≥4**. Le **storage durable lui-même** et le **storage burn** divergent de L1 → ce n'est plus seulement une incompat receipt/indexer (🟡) mais une **divergence d'équivalence L1 persistée + écart de fonds (storage fees)** → **sévérité réévaluée 🔴**. Déterministe inter-nœuds Tezos X (pas de fork interne), mais casse l'équivalence L1 et tout rejeu/preuve contre L1. Déclencheur : **tout record Michelson à ≥4 champs** (très courant : ledgers FA2, etc.). Jamais testé (les tests `lazy_storage_diff.rs` n'utilisent que `nat`/`unit`/`Int`).
**Fix unique** : ajouter un vrai mode `Optimized` (replie-combs ≥4 en `Seq`) à mir et l'appliquer partout SAUF où L1 utilise vraiment `Optimized_legacy` (PACK : `script_ir_translator.ml:5516`). Cela ferme #13 (clé+valeur+storage), #41 (lambda) et les 5 champs ci-dessus d'un coup.
**Linear** : non tracké (au-delà de L2-1598/L2-1400 qui ne couvrent pas ces champs).

## Candidats écartés
8 candidats réfutés (round-trip décodage, negative-zero, cohérence interne storage/receipt sur arités < 4). Détail : transcript workflow `wp2utzn2v`.

## Vecteurs de test
Clés big_map de divers types → comparer (a) le path durable et (b) le big_map_diff du receipt avec l'oracle `octez-client`/L1.
