# 14 — PACK : octets canoniques Micheline & coût d'encodage

> **Domaine** mir-vs-proto · **Sévérité max** 🔴 · **Axes** B6, B7 · **Statut** ✅ OPUS — 0 finding de sûreté ; **bytes PACK identiques L1↔mir** ; 1 obs 🔵 coût 125 vs 100 **intentionnelle/trackée (L2-1559)** — workflows `wmqmyak3c`/`wolmwujcf`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.
> Dépend de la fiche 13 (zarith). Alimente la fiche 16 (expr_hash).

## Objectif
Garantir l'identité **bit-à-bit** des octets produits par PACK entre mir et L1, et la cohérence du coût d'encodage Micheline.

## Invariant à prouver
`pack_mir(v) == pack_L1(v)` octet pour octet, pour toute valeur packable ; et `gas_pack_mir == gas_pack_L1`.

## Modèle de menace
Divergence d'**un seul octet** → `script_expr_hash` ≠ → toutes les clés big_map / comparaisons hashées divergent → **split de consensus direct**.

## Zones de code
- **L1** : `script_ir_translator.ml:157` (`pack_node` : préfixe `\x05` + `expr_encoding`), `:5613` (mode `Optimized_legacy`), `script_repr.ml` (`expr_encoding`, `Micheline.canonical_encoding`), `script_ir_unparser.ml:340`, `michelson_v1_gas.ml`/`script_repr_costs.ml`.
- **mir** : `serializer/encode.rs:251` (préfixe `0x05`), `:217` (`APP_GENERIC` écrit toujours bloc annots même vide), `:99` (`put_len` u32 BE), `constants.rs` (tags), `ast.rs:543/1005` (`into_micheline_optimized_legacy`), `gas.rs:1096` (`micheline_encoding_by_size`), `:1108` (`collect_micheline_size`).

## Checklist d'attaque
- [ ] Préfixe `0x05` ⟷ `pack_node`.
- [ ] Tags Micheline (NUMBER/STRING/BYTES/SEQ/APP_*) : 8 variantes APP (0/1/2/generic args ± annots) ⟷ L1 (00..0A).
- [ ] Longueurs : `u32` big-endian, largeur 4 octets, endianness.
- [ ] Normalisation comb : mir `BuildPrim2(Pair)` (paires binaires legacy) ⟷ L1 `Optimized_legacy` (**pas** de collapse Seq, contrairement à `Optimized` n≥4). Point de rupture si un chemin mir utilise un autre mode.
- [ ] Leaves optimized : Address/Contract/Key/KeyHash/Signature/ChainId → Bytes, Timestamp/Mutez/Nat → Int (`ast.rs:1078-1090`) ⟷ unparse L1.
- [ ] Address bytes : tag implicit/originated + 20 octets + suffixe entrypoint + padding `0x00` (`address_hash.rs:153`).
- [ ] **Coût** : mir PACK=0 (sérialisation non facturée, justif « pack_node gas-unaccounted ») — vérifier que L1 IPack ne charge QUE l'unparsing. Chemin storage (`encode_starting_with`) facture `micheline_encoding` (nodes*125 + zarith*25 + str*10) ⟷ L1. Pas de double-comptage entre chemin PACK et chemin storage.
- [ ] Annotations comptées comme str +1 (préfixe `%@:`) sauf Special (`gas.rs:1108-1145`) ⟷ règle L1.

## Findings confirmés
| Sév | Titre | L1 | mir | Input témoin | Statut |
|-----|-------|----|-----|--------------|--------|
**Aucun défaut de sûreté.** Point clé (confirmation négative) : **les octets PACK sont identiques L1↔mir** — PACK utilise `Optimized_legacy` des **deux** côtés (Pairs binaires imbriqués, **pas** de collapse `Seq`), même préfixe `0x05`, mêmes tags/longueurs (`interpreter.rs:2768-2774`/`ast.rs:1176-1180` vs `script_ir_translator.ml:5505-5516`/`script_ir_unparser.ml:365-371`). ⟹ ceci **corrobore le finding bigmap** : seul le `big_map_diff` *on-chain* utilise `Optimized` (collapse Seq), le PACK non — donc le finding bigmap ne concerne QUE la clé du diff, pas le PACK ni le `script_expr_hash`.

| Sév | Titre | mir | L1 (proto_023) | Impact | Statut |
|-----|-------|-----|----------------|--------|--------|
| 🔵 | Coût d'encodage Micheline **125 mg/nœud (mir) vs 100 (L1)** | `gas.rs:1100` | `script_repr_costs_generated.ml:33` | gas-metering seulement (pas de fonds) | **INTENTIONNEL — tracké [L2-1559](https://linear.app/tezos/issue/L2-1559)** |

**Obs (🔵, non-bug).** Re-pricing **délibéré** du gas de packing côté mir (commit `5f24559cda`, projet Linear *« Adjusting Michelson gas values »* / L2-1559 ; L2-1334 prévoit même 100→151). Tezos X re-benchmarke le gas Michelson sur le moteur mir → **divergence du gas L1 assumée** (pas de garantie d'équivalence gas bit-à-bit). `proto_023_PtSeouLo` n'invoque pas mir. Même classe que [gas-instruction-costs-and-formulas](gas-instruction-costs-and-formulas.md) (gas mir re-benchmarké). → pas d'action.

## Candidats écartés
8 candidats réfutés (préfixe/tags/longueurs, leaves, normalisation comb). Détail : transcripts `wmqmyak3c`/`wolmwujcf`.

## Vecteurs de test
Différentiel binaire via `octez-client convert data ... to binary` comme oracle ; valeurs avec adresses+entrypoints, combs, annotations.
