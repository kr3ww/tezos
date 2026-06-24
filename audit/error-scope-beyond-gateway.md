# 55 — Classification d'erreurs infra→revert hors gateway (helper + tezos_execution/MIR)

> **Domaine** kernel · **Sévérité max** 🟡 · **Axes** fresh-lens 2026-06-19 (étend #38 au-delà du gateway) · **Statut** ✅ sites identifiés (lens-confirmés) — à formaliser/fixer
> Complète [crac-error-scope-mapping](crac-error-scope-mapping.md) (#38), qui ne couvrait que `burn_gateway_residual`. Voir aussi l'« Élargissement » de #38.

## Objectif
Recenser les sites — **hors gateway EVM** — où une erreur infra/transitoire est classée en **Revert/Operation (catchable, permanent)** au lieu d'**Abort (transient → blueprint avorté/rejoué)**, en violation d'AGENTS.md §5/§7.

## Invariant à prouver
Toute erreur infra/storage/host (non-`PathNotFound`) → 5xx/Abort ; seules les erreurs user/permanentes → revert. Aucune erreur host avalée en `None`/`default`.

## Modèle de menace
Une erreur transitoire classée permanente → **état partiel committé** + risque de **divergence d'acceptation** entre nœuds sous faute infra. Fault-injection (pas attaquant) ; pas de mint/steal direct.

## Findings confirmés (lens-confirmés, fix à appliquer)

| Sév | Item | kernel (fichier:ligne) | Détail |
|-----|------|------------------------|--------|
| 🟡 | `IntoWithRemainder for EvmDbError` route 6 variantes en Revert | `revm/src/error.rs:50-56` | catch-all `other =>` Revert pour `MalformedBlockHash`/`UnexpectedBytesLength`/`InvalidBytecode` (corruption durable) + `BalanceOverflow`/`BalanceUnderflow` (invariant comptable) + `CommitMismatch`. Devrait être Abort (cf. `From<EvmDbError> for TezosXRuntimeError` `:116` qui les route bien en `Storage`→abort). Sites de levée atteignables : `world_state_handler.rs:511/525`, `code.rs:109`, `block.rs:30`, `lib.rs:747`. |
| 🟡 | Décodage code/storage **lu du durable** classé `Operation`→revert | `tezos_execution/src/lib.rs:1793/1798/1810` | `Micheline::decode_raw` d'un compte originé → `MichelineSerializationError` → catch-all `_ => CracError::Operation` (`enshrined_contracts.rs:111`). Corruption/skew post-migration = revert au lieu d'abort. Fix : distinguer décodage-de-storage (abort) vs décodage-d'input (revert). |
| 🟡 | `lookup_entrypoints` avale les erreurs host en `None` | `tezos_execution/src/lib.rs:1191-1193` (`.ok()?`×3), consommé `mir_ctx.rs:188`, `typechecker.rs:3793` | faute host pendant résolution d'entrypoint (CONTRACT/TRANSFER_TOKENS) → `NoSuchContract` permanent → revert. Contraste sain : `big_map_get_type` (`mir_ctx.rs:200`) thread l'erreur via `?`. Fix : renvoyer `Result<Option<_>,_>`. |
| 🔵 | `DepositReceiver::to_h160().unwrap_or_default()` (latent) | `kernel/src/apply.rs:769` | mint XTZ vers `0x0` si un receiver Tezos passait par là (inatteignable aujourd'hui — branche `Ethereum` seule). Footgun de refactor. Fix : `?`/`TryFrom`. |

**Note structurelle** : les catch-all `other =>` / `_ => CracError::Operation` (interdits AGENTS.md §2/§7) sont la cause — toute future variante infra sera classée revert par défaut. Rendre les matchs exhaustifs force une décision de scope explicite.
**Linear** : L2-1270 (Todo, bloqué) couvre la classe **côté gateway EVM** ; `IntoWithRemainder` en relève probablement ; les sites `tezos_execution`/MIR sont **hors L2-1270 → neufs**.

## Candidats écartés
Frontières vérifiées saines : `dispatch_crac_call` Michelson (`enshrined_contracts.rs:1247/1256` → BlockAbort), frontière kernel/PVM (`apply.rs:1402-1413`), récursion internal ops (`lib.rs:705-714`), `table.rs:80`/`global_counter.rs:56` (abi_decode = input → Revert correct). Détail : fresh-lens 2026-06-19.

## Vecteurs de test
Fault-injection host (I/O error non-PathNotFound) sur : add/sub_balance, load bytecode, décodage de storage d'un compte originé, résolution d'entrypoint → vérifier Abort (pas Revert).
