# Audit croisé — Tezos L1 ⟷ mir (VM Michelson Rust) ⟷ Tezos X (kernel L2 multi-runtimes)

Review **différentielle** de sécurité. La L1 (`src/proto_alpha/lib_protocol/`, OCaml) est la **spec de référence**. mir (`contrib/mir/`) réimplémente la VM Michelson en Rust ; le kernel Tezos X (`etherlink/kernel_latest/`) orchestre une L2 multi-runtimes (EVM + Michelson) avec **cross atomic calls (CRAC)**.

## ⏱️ Contexte RC (priorisation)

**RC du kernel Tezos X attendue lundi prochain (< 1 semaine).** On ne pourra pas tout explorer. **Focus sur le plus grave**, par impact : (1) context corruption, (2) mint/burn non autorisé (natif/FA1.2/FA2/ERC-20), (3) liveness, (4) freezing, (5) stealing.

> ⚠️ **mir = vecteur DIRECT de mint/burn/corruption** (pas seulement split de consensus). Un bug dans l'interpréteur/typechecker Michelson Rust produit du mint/burn/corruption sur n'importe quel contrat Michelson (ledger FA, **tickets**), **hors CRAC/bridge**, déterministe même si tous les nœuds sont d'accord. Vecteurs : tickets, arithmétique nat/mutez, ordre des clés big_map, sérialisation/hash.
>
> ⚠️ **`overflow-checks` est désactivé en release** (`Cargo.toml:153-156`) → les overflows arithmétiques **wrappent silencieusement** (corruption/mint), ce ne sont PAS des panics/liveness. Chaque `a−b`/`a*b` non `checked_`/`saturating_` sur valeur dérivée d'input est un candidat corruption/fonds.

## 🗳️ Classement = 2ᵉ vote Borda (6 lentilles × 51 fiches)

Après 2 passes de découverte (5 + 5 lentilles), réconciliation, et ajout de 11 fiches (G1-G6 + N1-N10), un **2ᵉ vote** a été mené par **6 agents Opus** (kernel · cross-runtime · vm/gas/sérialisation/crypto · adversarial · rc-risk · rollup/evm/gouvernance) **avec la consigne corrigée ci-dessus**. `Σ` = somme des 6 rangs (plus bas = plus prioritaire). 6/6 ont validé les fiches (`gaps-found` résiduels notés en bas). JSON bruts : `_review/revote-*.json`.

**Mouvements majeurs vs 1ᵉʳ vote** : `crypto-signature-correctness-malleability` 1ᵉʳ (high-S accepté par Tezos X / rejeté par L1 — témoin trivial) ; `mir-ticket-integrity` #4 ; les fiches mir fund-safety (`vm-arith-ediv`, `ser-*`, `vm-total-order`) remontées hors P3 ; `crac-depth-gas` (lead « 22 vs 100 » périmé) tombé à #31.

`Σ` = score agrégé · 🔴 fund-safety/consensus · 🟡 DoS/déviation · `†` créée hors 1ᵉʳ vote

---

## 📋 Ordre de priorité consolidé (1 → 51, score agrégé `Σ`)

1. **`Σ 29`** [crypto-signature-correctness-malleability](crypto-signature-correctness-malleability.md) — split / steal · 🔴 · ✅ **revu** (high-S = vuln historique **corrigée** `3f8dc203bc` → vérifier dans RC, S3 ; ed25519/P256 sains)
2. **`Σ 35`** [bridge-deposit-token-mint-authorization](bridge-deposit-token-mint-authorization.md) — mint non autorisé · 🔴 · ✅ **revu (0 finding, 17 réfutés)**
3. **`Σ 50`** [crac-value-conservation](crac-value-conservation.md) — mint / steal · 🔴 · ✅ **revu — 1 finding 🔵** (burn sub-mutez EVM→Michelson)
4. **`Σ 53`** [mir-ticket-integrity-and-conservation](mir-ticket-integrity-and-conservation.md) — mint (FA2/natif) · 🔴 · ✅ **revu (0 finding ; intégrité saine ; S2 test-gap)**
5. **`Σ 61`** [outbox-withdrawal-l2-to-l1](outbox-withdrawal-l2-to-l1.md) — freeze / steal · 🔴 · ✅ **revu (0 finding exploitable ; dépend du Solidity prédéployé)**
6. **`Σ 76`** [kernel-batch-and-crossruntime-revert-atomicity](kernel-batch-and-crossruntime-revert-atomicity.md) — corruption / freeze / steal · 🔴 · ✅ **revu (0 finding, 19 réfutés)**
7. **`Σ 80`** [kernel-storage-migration-upgrade](kernel-storage-migration-upgrade.md) — corruption (1ᵉʳ bloc post-upgrade) · 🔴 · ✅ **revu (0 finding propre, 13 réfutés)**
8. **`Σ 83`** [kernel-panics-and-arithmetic-overflow](kernel-panics-and-arithmetic-overflow.md) — corruption/mint (wrap) / liveness · 🔴 · ✅ **revu (0 finding, 23 réfutés)**
9. **`Σ 85`** [simulation-side-effect-isolation](simulation-side-effect-isolation.md) — mint / freeze (via RPC) · 🔴 · ✅ **revu (0 finding ; isolation saine, 1 note hardening)**
10. **`Σ 99`** [vm-arith-ediv-mutez-overflow](vm-arith-ediv-mutez-overflow.md) — mint / corruption · 🔴 · ✅ **revu (0 finding)**
11. **`Σ 103`** [predeployed-bridge-contracts-trust](predeployed-bridge-contracts-trust.md) — steal / mint · 🔴 · ✅ **revu (0 finding, 29 réfutés, .sol lus)**
12. **`Σ 108`** [outbox-flush-reboot-atomicity](outbox-flush-reboot-atomicity.md) — steal (double-claim) · 🔴 · ✅ **revu (0 finding, 15 réfutés)**
13. **`Σ 109`** [bigmap-key-encoding-consistency](bigmap-key-encoding-consistency.md) — corruption · 🔴 · ✅ **revu — 🔴 1 finding NOUVEAU** (receipt big_map_diff `optimized_legacy` vs L1 `Optimized`, comb arité ≥4) + 1 🟡 corrigé
14. **`Σ 111`** [boundary-authorization-gap-l1-vs-kernel](boundary-authorization-gap-l1-vs-kernel.md) — mint / steal · 🔴 · ✅ **revu (0 sûreté ; 1 🔵 conformité connue L2-563)**
15. **`Σ 111`** [boundary-header-trust](boundary-header-trust.md) — steal (usurpation identité) · 🔴 · ✅ **revu (0 finding, 7 réfutés)**
16. **`Σ 124`** [sequencer-forced-inclusion-censorship](sequencer-forced-inclusion-censorship.md) — freeze / corruption (wrap) · 🔴 · ✅ **revu (0 finding, 14 réfutés ; lead wrap réfuté)**
17. **`Σ 125`** [kernel-upgrade-authorization](kernel-upgrade-authorization.md) — steal-all / backdoor · 🔴 · ✅ **revu (0 finding nouveau, 15 réfutés)**
18. **`Σ 127`** [boundary-replay-and-idempotence](boundary-replay-and-idempotence.md) — double-spend / mint · 🔴 · ✅ **revu (0 finding, 18 réfutés)**
19. **`Σ 128`** [evm-transient-warm-reset-inter-tx](evm-transient-warm-reset-inter-tx.md) — mint / steal (EIP-1153) · 🔴 · ✅ **revu — mécanisme commit_tx no-op CONFIRMÉ mais BY-DESIGN/connu (L2-1364 Canceled, L2-983 Done) ; non actionnable**
20. **`Σ 133`** [boundary-address-mapping-and-aliasing](boundary-address-mapping-and-aliasing.md) — steal (collision alias) · 🔴 · ✅ **revu (0 finding, 19 réfutés)**
21. **`Σ 136`** [vm-total-order-and-iteration](vm-total-order-and-iteration.md) — corruption / steal (lookup ledger) · 🔴 · ✅ **revu (0 finding, 6 réfutés)**
22. **`Σ 138`** [ser-zarith-bigint-encoding](ser-zarith-bigint-encoding.md) — corruption / hash · 🔴 · ✅ **revu (0 finding, 12 réfutés)**
23. **`Σ 142`** [ser-pack-canonical-bytes-and-cost](ser-pack-canonical-bytes-and-cost.md) — corruption (hash) · 🔴 · ✅ **revu (0 finding ; bytes OK ; obs 🔵 coût 125≠100 intentionnel L2-1559)**
24. **`Σ 143`** [crac-origination-determinism](crac-origination-determinism.md) — steal / corruption (KT1) · 🔴 · ✅ **revu (0 finding, 12 réfutés)**
25. **`Σ 145`** [sequencer-key-rotation-replay](sequencer-key-rotation-replay.md) — steal (rejeu) · 🔴 · ✅ **revu — 🟡 CONFIRMÉ mais CONNU** (Linear L2-1359, Backlog, team-rated low ; cf. aussi L2-1646 In Progress)
26. **`Σ 146`** [ser-blake2b-expr-hash-chain](ser-blake2b-expr-hash-chain.md) — corruption (hash) · 🔴 · ✅ **revu (hash chain sain ; 1 🟡 NOUVEAU gas big_map clé 32≠réelle ; re-confirme #13)**
27. **`Σ 150`** [crac-reentrancy-and-originator](crac-reentrancy-and-originator.md) — steal / double-spend · 🔴 · ✅ **revu (0 finding, 14 réfutés)**
28. **`Σ 156`** [kernel-durable-storage-state-root](kernel-durable-storage-state-root.md) — corruption · 🔴 · ✅ **revu (0 finding, 16 réfutés)**
29. **`Σ 156`** [ser-unpack-decode-soundness](ser-unpack-decode-soundness.md) — corruption (soundness) · 🔴 · ✅ **revu — 1 🟡 nesting depth CONNU (L2-1662 won't-fix) ; reste sain**
30. **`Σ 161`** [block-commitment-coverage-replay](block-commitment-coverage-replay.md) — corruption (fraud-proof) · 🔴 · ✅ **revu (0 finding, 11 réfutés)**
31. **`Σ 161`** [crac-depth-gas-and-economic-arbitrage](crac-depth-gas-and-economic-arbitrage.md) — mint / liveness · 🔴 · ✅ **revu (0 finding, 10 réfutés)**
32. **`Σ 169`** [evm-7702-delegation-semantics](evm-7702-delegation-semantics.md) — steal · 🔴 · ✅ **revu (0 finding, 11 réfutés)**
33. **`Σ 169`** [kernel-nondeterminism-iteration-order](kernel-nondeterminism-iteration-order.md) — corruption (fork) · 🔴 · ✅ **revu (0 finding, 11 réfutés)**
34. **`Σ 177`** [dal-availability-and-blueprint-integrity](dal-availability-and-blueprint-integrity.md) — corruption / fork · 🔴 · ✅ **revu — 1 🔵 NOUVEAU (fuite chunks orphelins) ; 15 réfutés**
35. **`Σ 184`** [crac-receipt-ordering-consensus](crac-receipt-ordering-consensus.md) — corruption / split · 🔴 · ✅ **revu (0 finding, 14 réfutés)**
36. **`Σ 193`** [kernel-operation-application-differential](kernel-operation-application-differential.md) — corruption / mint · 🔴 · ✅ **revu (0 finding, 19 réfutés)**
37. **`Σ 206`** [vm-arith-shift-slice-concat-bounds](vm-arith-shift-slice-concat-bounds.md) — corruption · 🔴 · ✅ **revu (0 finding, 7 réfutés)**
38. **`Σ 207`** [crac-error-scope-mapping](crac-error-scope-mapping.md) — corruption / liveness · 🔴 · ✅ **revu — 1 🟡 (burn_gateway_residual infra→Revert ; partiellement connu L2-1270) ; 7 réfutés**
39. **`Σ 216`** [crac-type-marshalling-boundary](crac-type-marshalling-boundary.md) — corruption / liveness · 🟡 · ✅ **revu (0 finding, 11 réfutés)**
40. **`Σ 225`** [evm-spec-equivalence-precompiles](evm-spec-equivalence-precompiles.md) — split / corruption · 🔴 · ✅ **revu (0 finding, 17 réfutés)**
41. **`Σ 228`** [vm-pack-unpack-typing](vm-pack-unpack-typing.md) — validité · 🟡 · ✅ **revu — 🔴 NOUVEAU lambda non normalisé (PACK divergent) + 🟡 APPLY capture (connu L2-1634)**
42. **`Σ 232`** [gas-milligas-arithmetic-model](gas-milligas-arithmetic-model.md) — split receipt · 🔴 · ✅ **revu (0 finding, 12 réfutés)**
43. **`Σ 245`** [vm-type-comparability-wellformedness](vm-type-comparability-wellformedness.md) — validité · 🔴 · ✅ **revu (1 obs 🔵 annot Elt ; 6 réfutés)**
44. **`Σ 247`** [boundary-inbox-deserialization-dos](boundary-inbox-deserialization-dos.md) — liveness · 🟡 · ✅ **revu (0 finding, 14 réfutés)**
45. **`Σ 248`** [gas-micheline-decode-metering-hole](gas-micheline-decode-metering-hole.md) — DoS / sous-facturation · 🟡 · ✅ **revu (0 finding, 5 réfutés)**
46. **`Σ 248`** [per-block-state-growth-bound](per-block-state-growth-bound.md) — liveness (wedge) · 🟡 · ✅ **revu (0 finding, 16 réfutés)**
47. **`Σ 248`** [vm-lambda-apply-self-entrypoints](vm-lambda-apply-self-entrypoints.md) — validité / routage · 🔴 · ✅ **revu (🟡 EMIT %default connu L2-1664 ; 🔴 APPLY dup-ticket connu L2-1634)**
48. **`Σ 250`** [gas-instruction-costs-and-formulas](gas-instruction-costs-and-formulas.md) — split receipt · 🔴 · ✅ **revu + bisimulation : famille 🔵 de 5 charges de typecheck omises (UPDATE n, DUP n, SELF %ep, check_printable string/view) — toutes NON TROUVÉES**
49. **`Σ 260`** [gas-cost-composition-model](gas-cost-composition-model.md) — split receipt · 🔴 · ✅ **revu (0 finding, 5 réfutés)**
50. **`Σ 265`** [vm-instr-gating-and-stack-limits](vm-instr-gating-and-stack-limits.md) — validité · 🟡 · ✅ **revu (1 🟡 NOUVEAU type_size 2001 ; 10 réfutés)**
51. **`Σ 275`** [gas-crypto-cost-and-key-coverage](gas-crypto-cost-and-key-coverage.md) — split receipt · 🟡 · ✅ **revu (BLS key undercharge — INERTE car BLS feature OFF ; partiellement connu L2-1682 ; 5 réfutés)**

---

## Paliers (gaps naturels de `Σ`)

- **P0 — `Σ ≤ 85` (rangs 1-9)** : à staffer en premier. crypto-sig · bridge-mint · value-conservation · ticket · outbox-withdrawal · revert-atomicity · migration · panics/overflow · simulation.
- **P1 — `Σ 99-150` (rangs 10-27)** : sous-tête à `Σ≤111` (vm-ediv, predeployed, outbox-flush, bigmap-encoding, auth-gap, header-trust). Puis censorship, upgrade-auth, replay, evm-transient, aliasing, total-order, ser-zarith/pack, origination, seqkey-replay, blake2b, reentrancy.
- **P2 — `Σ 156-193` (rangs 28-36)** : durable-storage, unpack-soundness, block-commitment, depth-gas, evm-7702, nondeterminism, DAL, receipt-ordering, op-differential.
- **P3 — `Σ ≥ 206` (rangs 37-51)** : shift/slice bounds, error-scope, type-marshalling, evm-spec, vm-typing, gas-*, inbox-dos, state-growth, lambda-apply, instr-gating. Validité/split-receipt — rendement RC plus faible.

## Pistes chaudes prioritaires (témoins vérifiés par ≥2 agents)

- 🔴 **secp256k1 high-S accepté** (`tezos-crypto-rs` `parse_standard_slice`+`verify`) alors que L1 le **rejette** (`secp256k1.ml:330`) → split + malléabilité sur tout `CHECK_SIGNATURE` ; commentaire « low-S check » (`constants.rs:186`) **jamais implémenté** → fiche 1.
- 🔴 **`amount as u64`** deposit « obviously safe as we deposit CTEZ » (`bridge.rs:293`) → fiche 2.
- 🔴 **Résidu wei→mutez brûlé** (`headers.rs:165`) + balance `BigUint` non capée 2^63 (`account_storage.rs:113`) → fiche 3.
- 🔴 **Tickets** : duplication via partage `Rc` / `JOIN` over-add / `SPLIT` lossy → mint FA2/natif → fiche 4.
- 🔴 **Outbox precompile sans burn** + **`write_output` non atomique vs reboot ticks** (SDK l'interdit, `outbox.rs:188`) → fiches 5, 12.
- 🔴 **Migration au bump `STORAGE_VERSION` V61** → fiche 7.
- 🔴 **`overflow-checks` OFF** → `now − timestamp` wrappe → flush forcé + `clear_all_blueprints` (`delayed_inbox.rs:317`) → fiches 8, 16.
- 🔴 **Upgrade reveal sans hash whitelisté** + payload admin réinterprété (`upgrade.rs:119`, `parsing.rs:903`) → fiche 17.
- 🔴 **EVM `commit_inner` ≠ `finalize`** → transient/warm fuit entre tx → fiche 19.
- 🔴 **Double encodage clé big_map** `0x05`+blake2b vs Micheline brut (`mir_ctx.rs:1023` vs `:1324`) → fiche 13.

## Matrice de couverture (impact grave → fiches)

| Impact | Fiches (rang) |
|--------|---------------|
| **Context corruption** | revert-atomicity(6) · migration(7) · panics-wrap(8) · bigmap-encoding(13) · total-order(21) · ser-zarith/pack/blake2b/unpack(22,23,26,29) · block-commitment(30) · nondeterminism(33) · DAL(34) · receipts(35) · op-differential(36) |
| **Mint/burn non autorisé** | crypto-sig(1) · bridge-deposit(2) · value-conservation(3) · **mir-ticket(4)** · simulation(9) · **vm-arith-ediv(10)** · auth-gap(14) · replay(18) · evm-transient(19) · depth-gas(31) |
| **Liveness** | panics(8) · censorship(16) · depth-gas(31) · error-scope(38) · inbox-dos(44) · state-growth(46) |
| **Freezing funds** | outbox-withdrawal(5) · revert-atomicity(6) · value-conservation(3) · censorship(16) · error-scope(38) |
| **Stealing funds** | crypto-sig(1) · predeployed(11) · outbox-flush(12) · auth-gap(14) · header-trust(15) · upgrade-auth(17) · evm-transient(19) · aliasing(20) · origination(24) · seqkey-replay(25) · reentrancy(27) · evm-7702(32) |

## 🟨 Gaps résiduels (6/6 `gaps-found`) — hors périmètre des 51 fiches Rust/OCaml

- **Bytecode Solidity prédéployé** (bridge XTZ/FA, internal forwarder) : le couplage `amount↔burn` du retrait y vit → **audit Solidity dédié** requis (la fiche 11 n'audite que l'ancrage de confiance Rust).
- **Harness de reboot/reorg forcé manquant** : prérequis pour valider 5+ fiches liveness/atomicité (outbox-flush, block-commitment, censorship, migration, batch-atomicity). → reco rc-risk : allouer 1 personne à ce harness dès lundi.
- **revm / EIP (7702, 1153, spec)** : dépendent d'une lib externe non vendorée → oracle L1 partiel, confiance moyenne sur 3 fiches EVM.

## 🆕 Round complétude (2026-06-19) — corrections + 8 fiches ajoutées (#52-#59)

Après traitement des 51 fiches, une **flotte de lentilles fraîches** (relancée sur le dossier `audit/` complet) a produit :

**Corrections de fiches existantes (dette sous-évaluée) :**
- **#13 bigmap-key-encoding** : ÉLARGI 🟡→🔴. La cause racine (`optimized_legacy` vs `Optimized` de L1) touche **storage de contrat durable + storage burn + valeur big_map + params d'op interne + EMIT + capture APPLY**, pas seulement la clé du receipt. La portée « storage OK » était fausse pour les combs ≥4.
- **#38 crac-error-scope** : ÉLARGI. Le défaut est au niveau du **helper `IntoWithRemainder`** (6 variantes infra/invariant → Revert), pas du seul `burn_gateway_residual`. « Autres précompiles corrects » était faux.

**Nouvelles fiches (à passer au pipeline find→verify) :**

| # | Fiche | Domaine | Sév. | Statut |
|---|-------|---------|------|--------|
| 52 | [kernel-fee-market-eip1559](kernel-fee-market-eip1559.md) | kernel | 🔴 | TODO |
| 53 | [kernel-snapshot-keyspace-primitive](kernel-snapshot-keyspace-primitive.md) | kernel | 🔴 | TODO |
| 54 | [enshrined-contracts-financial-audit](enshrined-contracts-financial-audit.md) | kernel | 🔴 | TODO |
| 55 | [error-scope-beyond-gateway](error-scope-beyond-gateway.md) | kernel | 🟡 | ✅ sites lens-confirmés |
| 56 | [kernel-subblock-sbl](kernel-subblock-sbl.md) | kernel | 🟡 | TODO |
| 57 | [kernel-storage-fees-balance-updates](kernel-storage-fees-balance-updates.md) | kernel | 🟡 | TODO |
| 58 | [kernel-linked-list-integrity](kernel-linked-list-integrity.md) | kernel | 🟡 | TODO |
| 59 | [vm-hardcoded-context-values](vm-hardcoded-context-values.md) | mir-vs-proto | 🟡 | TODO (probablt by-design) |

**Hors-scope acté (chantier séparé post-RC)** : le **node OCaml** (`etherlink/bin_node/`) — non-consensus (correction d'outil/séquenceur). Seul point « état faux » à noter : `tezosx.ml:86` décodage balance `Z.to_int64` tronque/crash si balance > 2^63 (lié au cap non borné de #22). Le reste (décodeurs node↔kernel, prevalidator, conversions fee RPC) = passe différentielle node↔kernel post-RC.

## Couverture

52 axes bruts (passe 1, 5 lentilles) → 35 fiches → +6 (G1-G6) +10 (N1-N10, passe 2) = 51 fiches re-votées par 6 lentilles (Borda) → **+8 fiches (#52-#59) au round complétude** + bisimulation gas typecheck + corrections #13/#38 = **59 fiches**. JSON : `_review/revote-*.json` (+ `_review/*.json` des passes de découverte). Findings consolidés : `findings.md`.
