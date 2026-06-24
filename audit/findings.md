# Registre des findings confirmés — audit Tezos X

Findings ayant survécu à la vérif Opus adversariale (cf. `index.md` pour les fiches, transcripts workflows pour le détail). Croisés avec l'export Linear.

## 🆕 Nouveaux (non trackés Linear) — à remonter

| Sév | Finding | Fiche | Réf code | Linear |
|-----|---------|-------|----------|--------|
| 🔴 | **`optimized_legacy` (mir) vs `Optimized` (L1) — divergence d'encodage des combs ≥4 sur TOUS les champs sérialisés.** ÉLARGI 2026-06-19 : pas seulement la clé du receipt big_map_diff, mais aussi **storage de contrat (durable) + storage burn + valeur big_map + params d'op interne + EMIT + capture APPLY**. mir n'a aucun mode `Optimized` (replie-combs). → équivalence L1 persistée + écart de fonds (storage fees). *(envoyé à François ; cause racine commune avec le lambda #41)* | [bigmap-key-encoding-consistency](bigmap-key-encoding-consistency.md) (#13) | `ast.rs:1172-1180` (racine) ; `lib.rs:1578/641/809/2032`, `mir_ctx.rs:1322/1366` vs `script_ir_unparser.ml:354-361` | **NON TROUVÉ** |
| 🟡 | **Gas lookup big_map : mir charge la taille RÉELLE de la clé, L1 une constante 32o** (`big_map_elt_size = Script_expr_hash.size`, overlay keyé sur le hash) → gas divergent sur MEM/GET/UPDATE/GET_AND_UPDATE. Pas de fonds. | [ser-blake2b-expr-hash-chain](ser-blake2b-expr-hash-chain.md) (#26) | `michelson_v1_gas.ml:114` vs `gas.rs` (coût big_map) | **NON TROUVÉ** (adjacents L2-1545 *Done*, L2-1316 *Backlog*) |
| 🔴 | **Code de lambda non normalisé → PACK divergent (UNPACK→PACK)** : mir stocke le Micheline du corps verbatim, L1 normalise les littéraux PUSH en `Optimized` → octets PACK différents (ex. `(Pair 1 1 1)` vs `(Pair 1 (Pair 1 1))`) → blake2b/expr_hash/CHECK_SIGNATURE/clés big_map divergents = **divergence d'équivalence L1 déterministe** (mir ≠ L1 ; pas un fork inter-nœuds Tezos X). (Documenté `DESIGN.md`, non tracké Linear.) | [vm-pack-unpack-typing](vm-pack-unpack-typing.md) (#41) | `script_ir_translator.ml:2050-2055` vs `typechecker.rs:4866`/`ast.rs:1119` | **NON TROUVÉ** (L2-1400/L2-1384 *Done* mais ratent ce chemin) |
| 🔵 | Fuite de chunks de blueprint orphelins si `nb_chunks` réduit (`delete_blueprint` n'itère que `0..nb_chunks`) — storage leak, déclenchable séquenceur, pas de fonds. | [dal-availability-and-blueprint-integrity](dal-availability-and-blueprint-integrity.md) (#34) | `blueprint_storage.rs:987` | **NON TROUVÉ** (adjacent L2-1395, autre bug) |
| 🟡 | mir n'impose pas `michelson_maximum_type_size = 2001` → accepte des types plus gros que L1 (`Type_too_large`). Divergence d'équivalence L1 (mir sur-ensemble). | [vm-instr-gating-and-stack-limits](vm-instr-gating-and-stack-limits.md) (#50) | (L1 rejette > 2001 symboles) | **NON TROUVÉ** (famille L2-1662, classé won't-fix) |
| 🔵 | Annotations sur `Elt` (map/big_map littéraux) acceptées par mir, rejetées par L1 non-legacy — purement syntaxique (valeur identique), accept-vs-reject. | [vm-type-comparability-wellformedness](vm-type-comparability-wellformedness.md) (#43) | `typechecker.rs:3967` vs `script_ir_translator.ml:2131-2135` | **NON TROUVÉ** (analogue L2-1376 *Done*) |
| 🔵 | **Famille « charges de gas de typecheck omises par MIR »** (bisimulation `typechecker.rs` ⟷ `script_ir_translator.ml`) : **UPDATE n** (helper 0 call-site), **DUP n** (aucun helper), **SELF %ep** (`find_entrypoint` non facturé), **check_printable** sur littéraux string + noms de vue. Toutes typecheck-only, bornées, pas de fork. | [gas-instruction-costs-and-formulas](gas-instruction-costs-and-formulas.md) (#48) | F1-F5, voir fiche (MIR omet le `Gas.consume` que L1 applique) | **NON TROUVÉ** (×5 ; axe typecheck de L2-1316 jamais itemisé) |

## ✅ Connus / trackés (Linear) — pas d'action neuve

| Sév | Finding | Fiche | Linear (statut) |
|-----|---------|-------|-----------------|
| 🟡 | Rotation de clé séquenceur rejouable (signature liée à la seule clé pub, pas de domain separation) | [sequencer-key-rotation-replay](sequencer-key-rotation-replay.md) (#25) | **L2-1359** (Backlog, team-rated low) |
| 🟡 | UNPACK accepte nesting non-Lambda > 10 000 que L1 rejette (`Some` vs `None`) | [ser-unpack-decode-soundness](ser-unpack-decode-soundness.md) (#29) | **L2-1662** (Backlog, **won't-fix**) |
| 🔵 | Pas de re-check `emptiable`/allocation par op de batch après frais (kernel accepte, L1 rejette `Empty_implicit_contract`) — pas de fonds | [boundary-authorization-gap-l1-vs-kernel](boundary-authorization-gap-l1-vs-kernel.md) (#14) | **L2-563** (Backlog, P0, bloqué par L2-438) |
| 🔵 | Coût d'encodage Micheline 125 mg/nœud (mir) vs 100 (L1) — re-pricing **intentionnel** | [ser-pack-canonical-bytes-and-cost](ser-pack-canonical-bytes-and-cost.md) (#23) | **L2-1559** (projet « Adjusting Michelson gas values ») |
| 🔴 | APPLY n'enforce pas `check_packable(~allow_contract:false)` sur le type capturé → accepte contract/ticket/big_map/operation que L1 rejette. **Angle 🔴 : APPLY(ticket) → lambda duplicable → `DUP` duplique le ticket = mint.** | [vm-pack-unpack-typing](vm-pack-unpack-typing.md) (#41), [vm-lambda-apply](vm-lambda-apply-self-entrypoints.md) (#47) | **L2-1634** (In Review ; ticket-linéarité escaladé dans le ticket ; siblings L2-1638/1639, gas L2-1643) |
| 🟡 | `EMIT %default` accepté par mir, rejeté par L1 (`Unexpected_default`) | [vm-lambda-apply-self-entrypoints](vm-lambda-apply-self-entrypoints.md) (#47) | **L2-1664** (Backlog, post-mainnet ; voisin L2-1665) |
| 🟡 | `burn_gateway_residual` + **helper `IntoWithRemainder` (6 variantes)** + décodage storage→revert + `lookup_entrypoints` avale erreur host : erreurs infra classées Revert au lieu d'Abort (fault-injection only). ÉLARGI 2026-06-19 hors gateway. | [crac-error-scope-mapping](crac-error-scope-mapping.md) (#38), [error-scope-beyond-gateway](error-scope-beyond-gateway.md) (#55) | **PARTIELLEMENT** — classe gateway = **L2-1270** (Todo, bloqué) ; sites helper/tezos_execution/MIR = neufs |
| 🔴 | **`COMPARE` sur `signature` ordonne par tag de variante puis octets (MIR) vs octets bruts seuls (L1)** → signe opposé + `Ed25519(X)`≠`Unknown(X)` mêmes octets (MIR) vs égal (L1) → ordre **et dédup** des clés SET/MAP/BIG_MAP de type signature divergent → **état storage divergent**. Sans dépendance BLS/gas, atteignable par contrat non privilégié. | [vm-total-order-and-iteration](vm-total-order-and-iteration.md) (#3) | `signature.rs:26-34` vs `signature_v3.ml:657-663` | **CONNU L2-1640 (In Review)** |
| 🟡 (BLS-inerte) | Littéraux **BLS** key/signature invalides (point hors courbe/sous-groupe) acceptés par MIR, rejetés par L1 — bytes + b58 | [vm-total-order-and-iteration](vm-total-order-and-iteration.md) (#3, bisim) | `interpreter.rs` typecheck_value | **CONNU L2-1647 (key) / L2-1648 (sig)**, In Progress (BLS feature OFF → inerte) |
| 🔵 (inerte) | Désérialisation de clé/signature **BLS** sous-facturée (~1233× ; KEY_HASH cost appliqué à la clé complète) → DoS. **MAIS BLS non supporté actuellement (feature OFF) → inerte en pratique**, à ré-évaluer si BLS réactivé | [gas-crypto-cost-and-key-coverage](gas-crypto-cost-and-key-coverage.md) (#51) | **PARTIELLEMENT** — racine = **L2-1682** (Backlog P0) ; angle DoS + `signature` non couverts |

## 🟦 Accepté (décision équipe)

| Sév | Finding | Fiche | Note |
|-----|---------|-------|------|
| 🔵 | Burn silencieux de la fraction sub-mutez (< 1 mutez/appel) sur transfert EVM→Michelson | [crac-value-conservation](crac-value-conservation.md) (#3) | **known & acceptable** (perte négligeable, pas de fix RC) |
| by-design | `commit_tx` no-op → warm/cold + transient EIP-1153 partagés entre crossings CRAC frères (op Michelson = 1 tx EVM, « Model A ») | [evm-transient-warm-reset-inter-tx](evm-transient-warm-reset-inter-tx.md) (#19) | **by-design** : transient = L2-1364 (Canceled) ; warm/cold = L2-983 (Done) |

## ✔️ Corrigés (vérifier présence dans la branche RC)

| Sév | Finding | Fiche | Fix |
|-----|---------|-------|-----|
| 🔵 (hist.) | secp256k1 **high-S accepté** (malléabilité / split L1) | [crypto-signature-correctness-malleability](crypto-signature-correctness-malleability.md) (#1) | commit `3f8dc203bc` (→ vérifier dans RC, `suggestions.md` S3) |
| 🟡 (hist.) | Hash de clé big_map sans préfixe `0x05` (≠ `Script_expr_hash`) | [bigmap-key-encoding-consistency](bigmap-key-encoding-consistency.md) (#13 F2) | `kernel_latest` `7ad3b5d9a5` (affectait `kernel_farfadet_r4_su` ; → S4 confirmer RC = `kernel_latest`) |

## 🔬 Axes ajoutés (round complétude 2026-06-19) — à passer au pipeline find→verify

Proposés par la flotte de lentilles fraîches relancée sur `audit/` complet. Pas encore passés au pipeline adversarial complet (sauf #55, sites lens-confirmés). À investiguer.

| Fiche | Domaine | Sév. potentielle | Pourquoi |
|-------|---------|------------------|----------|
| [kernel-fee-market-eip1559](kernel-fee-market-eip1559.md) (#52) | kernel | 🔴 | base_fee softfloat (déterminisme cross-arch + node↔kernel), wrap U256 — jamais audité |
| [kernel-snapshot-keyspace-primitive](kernel-snapshot-keyspace-primitive.md) (#53) | kernel | 🔴 | primitive d'atomicité bas-niveau (reboot recovery, `expect`/`unreachable!`) — jamais auditée en propre |
| [enshrined-contracts-financial-audit](enshrined-contracts-financial-audit.md) (#54) | kernel | 🔴 | plus gros module (5461 l.), vecteur mint/burn — jamais sujet primaire |
| [error-scope-beyond-gateway](error-scope-beyond-gateway.md) (#55) | kernel | 🟡 | ✅ sites lens-confirmés (helper `IntoWithRemainder`, décodage storage, `lookup_entrypoints`) — fix à appliquer |
| [kernel-subblock-sbl](kernel-subblock-sbl.md) (#56) | kernel | 🟡 | production bloc tx-par-tx (replay/idempotence BIP) |
| [kernel-storage-fees-balance-updates](kernel-storage-fees-balance-updates.md) (#57) | kernel | 🟡 | balance updates storage doivent sommer à 0 (financier) |
| [kernel-linked-list-integrity](kernel-linked-list-integrity.md) (#58) | kernel | 🟡 | intégrité file on-disk (freeze/orphelin) |
| [vm-hardcoded-context-values](vm-hardcoded-context-values.md) (#59) | mir | 🟡 | VOTING_POWER/TOTAL/MIN_BLOCK_TIME câblés (probablt by-design) |

**Hors-scope (post-RC)** : node OCaml `bin_node/` — non-consensus ; seul point à noter : décodage balance `Z.to_int64` (`tezosx.ml:86`) tronque/crash si balance > 2^63 (lié au cap non borné #22).

---
_Tout le reste des fiches revues : 0 finding (vérifié sain). Voir statuts ✅ dans `index.md`._
