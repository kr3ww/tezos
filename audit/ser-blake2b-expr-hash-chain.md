# 16 — Chaîne PACK → BLAKE2b → expr_hash (consensus)

> **Domaine** mir-vs-proto · **Sévérité max** 🔴 · **Axes** B11 · **Statut** ✅ OPUS — hash chain sain ; re-confirme #13 (receipt diff) ; **1 🟡 NOUVEAU** (gas big_map clé 32≠réelle, non tracké) — workflow `wqnm8uh42`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.
> Fichier d'**intégration** : dépend de 13 (zarith) + 14 (PACK bytes).

## Objectif
Confirmer que `script_expr_hash` est calculé sur exactement les mêmes octets et avec le même algorithme/paramétrage Blake2b des deux côtés (clôture de l'invariant de hash).

## Invariant à prouver
`expr_hash_mir(v) == expr_hash_L1(v)` pour toute valeur — déterministe et cross-nœud.

## Modèle de menace
Hash sur une forme différente ou Blake2b mal paramétré → **toutes les clés big_map divergent** → split immédiat.

## Zones de code
- **L1** : `script_ir_translator.ml:170-174` (`hash_bytes [bytes]` sur bytes PACK **complets** avec `0x05`), `script_expr_hash.ml:25-37` (Blake2B 32 octets, préfixe b58 `expr(54)`), `michelson_v1_gas.ml:114` (`big_map_elt_size`).
- **mir** : chemin de hash de clé big_map / expr_hash (à localiser dans `ast/big_map.rs` / `interpreter.rs`), `gas.rs` (`blake2b`).

## Checklist d'attaque
- [ ] Entrée du hash = bytes PACK **avec** `0x05` (cf. fiche 14) des deux côtés.
- [ ] Blake2b-256, même personnalisation / longueur de sortie (32 octets).
- [ ] Coût : L1 `blake2b` sur longueur PACK ⟷ mir `gas.rs blake2b`.
- [ ] big_map key size fixe (`Script_expr_hash.size`) ⟷ mir.

## Findings confirmés
| Sév | Titre | L1 | mir | Input témoin | Statut |
|-----|-------|----|-----|--------------|--------|
**Hash chain sain.** Le `script_expr_hash` de clé big_map (chemin **storage**) matche L1 : mêmes bytes `0x05`+PACK en `Optimized_legacy` → même Blake2b-256 (32o, paramétrage correct) → même path. Sur les 4 « confirmés » : 2 = **re-découverte du finding [bigmap #13](bigmap-key-encoding-consistency.md)** (clé du *receipt* big_map_diff `optimized_legacy` vs L1 `Optimized`, comb ≥4 — déjà consigné là) ; 1 = no-`0x05` historique (#13 F2, corrigé). **1 NOUVEAU** ci-dessous.

| Sév | Titre | mir | L1 | Impact | Statut |
|-----|-------|-----|----|--------|--------|
| 🟡 | Coût gas lookup big_map : mir = taille **réelle** de clé vs L1 = **constante 32o** | `gas.rs` (coût big_map MEM/GET/UPDATE) | `michelson_v1_gas.ml:114` (`big_map_elt_size = Script_expr_hash.size = 32`) | gas divergent sur ops big_map (pas de fonds) | **NOUVEAU (Linear : NON TROUVÉ)** |

**Détail (nouveau).** L1 keye l'overlay big_map sur le hash Blake2b (32o constant) → `cost_N_IMap_{mem,get,update,get_and_update}` reçoit `size1 = 32` indépendamment du type de clé. mir alimente le même modèle avec la **taille réelle** de la clé → gas divergent pour MEM/GET/UPDATE/GET_AND_UPDATE big_map. Classe gas-metering (cf. [gas-instruction-costs-and-formulas](gas-instruction-costs-and-formulas.md)) ; rattachable à L2-1316 / projet « Adjusting Michelson gas values » (L2-1545 *Done* re-price mais ne traite pas la taille de clé). Pas de fonds.

## Candidats écartés
3 candidats réfutés (préfixe d'entrée du hash, paramètres Blake2b). Détail : transcript `wqnm8uh42`.

## Vecteurs de test
PACK connu → hash b58 attendu via `octez-client` ; clés big_map de divers types.
