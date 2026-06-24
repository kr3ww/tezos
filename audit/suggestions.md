# Suggestions de durcissement (defense-in-depth)

Recommandations d'amélioration qui **ne sont pas des findings** (pas de bug exploitable confirmé), mais qui réduisent le risque ou rendent une garantie explicite. Issues des vérifications Opus du pipeline d'audit. Format : sévérité hardening (P3 par défaut), origine, reco actionnable.

---

## S1 — Asserter l'invariant d'isolation de la simulation côté kernel

- **Origine** : fiche [simulation-side-effect-isolation](simulation-side-effect-isolation.md) — passe Haiku×6 → Opus×3 (2026-06-18). **0 finding confirmé**, mais noté indépendamment par 2 vérificateurs Opus.
- **Sévérité** : P3 (hardening — pas une faille du code audité).
- **Constat** : l'isolation des side-effects de simulation est **saine**, mais repose **entièrement** sur un invariant d'**environnement** non asserté dans le kernel :
  1. les inputs portant le tag `SIMULATION_TAG = 0xFF` (`kernel/src/parsing.rs:70`) n'atteignent jamais un host durable réel on-chain (hors framing protocole, jamais dans l'inbox L1) ;
  2. le node exécute la simulation dans un contexte jetable (`Evm_ro_context` = snapshot Irmin read-only, jamais re-committé — `etherlink/bin_node/lib_dev/evm_ro_context.ml:374`, `evm_state.ml:371`).
- **Risque résiduel** : le kernel lui-même ne pose aucune garde — il **persisterait** l'état (`commit_inner`, `promote`, écritures durables) s'il traitait un input `0xFF` sur un host réel non jeté (ex. régression d'environnement, nouveau point d'appel, refactor du node).
- **Reco actionnable** :
  - Ajouter une **garde explicite côté kernel** : « ne jamais `commit_inner`/`promote`/`store_write` durable si `is_simulation` » (ou au minimum un `debug_assert!` sur les chemins de commit lorsqu'on est en mode simulation).
  - **Documenter l'invariant** côté kernel (commentaire au point d'entrée de simulation + sur les fonctions de commit) pour qu'un futur contributeur ne le casse pas par mégarde.

---

## S2 — Couvrir par un test la création de ticket d'amount 0

- **Origine** : fiche [mir-ticket-integrity-and-conservation](mir-ticket-integrity-and-conservation.md) — workflow `wz61enluu` (2026-06-18).
- **Sévérité** : P3 (lacune de test — comportement correct mais non testé).
- **Constat** : `TICKET` retourne correctement `None` pour amount=0 (`contrib/mir/src/interpreter.rs:2906-2923`), conforme à alpha, **mais** le seul test `ticket()` (`:6814-6834`) n'exerce que amount=100. Une régression sur la branche zéro passerait inaperçue.
- **Reco** : ajouter un cas de test `TICKET 0 unit → None`.

---

## S3 — Confirmer la présence du fix high-S secp256k1 dans la branche RC

- **Origine** : fiche [crypto-signature-correctness-malleability](crypto-signature-correctness-malleability.md) — workflow `wz61enluu` (2026-06-18).
- **Sévérité** : P1 si absent de la RC (sinon N/A — déjà corrigé sur master).
- **Constat** : la divergence secp256k1 high-S (Tezos X acceptait / L1 rejette → split + malléabilité) a été **corrigée** par le commit `3f8dc203bc` (2026-04-22, `sdk/rust/crypto/src/hash.rs:727-729`, `if sig.s.is_high() { return Ok(false); }`, avec test de régression).
- **Reco** : **vérifier que `3f8dc203bc` est bien présent dans la branche de la RC** (sinon régression d'un finding de classe consensus-split). Confirmer aussi que le test de régression tourne en CI RC.

---

## S4 — Confirmer que la RC embarque `kernel_latest` (fix hash big_map 0x05)

- **Origine** : fiche [bigmap-key-encoding-consistency](bigmap-key-encoding-consistency.md) F2 — workflow `wp2utzn2v` (2026-06-18).
- **Sévérité** : P1 si la RC embarque un kernel antérieur (sinon N/A — corrigé dans `kernel_latest`).
- **Constat** : le hash de clé big_map sans préfixe `0x05` (≠ `Script_expr_hash` L1 → receipts/RPC `big_map` incompatibles) affectait `kernel_farfadet_r4_su` et antérieurs ; **corrigé dans `kernel_latest`** (`mir_ctx.rs:1023-1039`, `encode_for_pack`) par le commit `7ad3b5d9a5`. Le repo contient plusieurs versions de kernel.
- **Reco** : **confirmer que la RC ship `kernel_latest`** (avec `7ad3b5d9a5`), pas un kernel `farfadet_r*` antérieur. Sinon les `key_hash` exposés divergent du canonique L1.
