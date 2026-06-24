# 25 — Mapping erreur → scope (revert 4xx vs abort 5xx)

> **Domaine** boundary · **Sévérité max** 🔴 · **Axes** C10 · **Statut** ✅ OPUS — 1 finding 🟡 (burn_gateway_residual: infra→Revert), **partiellement connu (classe L2-1270)** ; 7 réfutés — workflow `wst2c6kas`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier que le mapping erreur→statut HTTP (4xx revert catchable vs 5xx abort bloc) ne permet ni manipulation de consensus, ni swallowing d'erreur infra, ni état partiel committé.

## Invariant à prouver
Toute erreur **infra/transient** → abort (5xx) ; toute erreur **permanente/op** → revert (4xx) ; classification identique sur tous les nœuds.

## Modèle de menace
Une erreur infra classée 4xx → un nœud catch, un autre abort → **split**. Infra→400 → état partiel persistant. 429↔500 fabriqué par le callee → manipulation de consensus.

## Zones de code
- **kernel** : `runtime_gateway.rs:241-274` (`classify_and_charge_crac_response` : 2xx/4xx revert/autre abort), `:242` (2xx sans `X-Tezos-Gas-Consumed` → revert), `enshrined_contracts.rs:56` (`From<TransferError> for CracError`), `tezosx-tezos-runtime/src/lib.rs:851` (`CracError::{Operation→400, OutOfGas→429, BlockAbort→500}`), `tezosx_journal.rs` (`tezosx_call_http` trace).

## Checklist d'attaque
- [ ] Erreur infra/storage (devrait être 5xx) classée 4xx → split. Recenser toutes les variantes.
- [ ] `FailedTo*` (infra) routés en BlockAbort via `From<TransferError>` — aucune ne fuit en `Operation` (400) → état partiel committé ?
- [ ] 2xx sans header gas → revert : un callee omettant le header force-t-il le revert d'un caller légitime ?
- [ ] Headers `X-Tezos-*` sur **tous** les chemins d'erreur (AGENTS.md §7) — un chemin sans header de gas → consommation incohérente.
- [ ] `tezosx_call_http` : trace enregistrée même sur erreur ? Cohérence trace/état sur abort.
- [ ] `?` qui swallowent un transient en permanent (ou l'inverse).
- [ ] **Échec `store_write` host : transient vs permanent** (refinement, agent K — AGENTS.md §7) : une écriture durable du gateway qui échoue (host storage) est-elle classée transient (abort/retry) et non permanent (op échouée avec état partiel committé) ? Auditer tous les `store_*` du chemin CRAC.

## Findings confirmés

| Sév | Titre | kernel (fichier:ligne) | Scénario | Impact | Statut |
|-----|-------|------------------------|----------|--------|--------|
| 🟡 | `burn_gateway_residual` classe une erreur infra/storage en **Revert** (catchable) au lieu d'**Abort** | `runtime_gateway.rs:525-545` (`.map_err(\|_\| CustomPrecompileError::Revert(...))` — jette l'`EvmDbError`) | panne I/O transitoire (`EvmDbError::Runtime` hors `PathNotFound`) pendant le burn du résidu sur un CRAC mutant | revert catchable au lieu d'abort du blueprint → risque d'acceptation d'état divergente sous faute infra | ⚠️ **PARTIELLEMENT CONNU** (classe = L2-1270, Todo/bloqué ; site précis non énuméré) |

**Détail.** Les ~10 autres précompiles utilisent `.map_err(\|e\| e.into_with_remainder(gas))?`, qui route `EvmDbError::Runtime` (hors `PathNotFound`) vers **Abort (5xx)** (`error.rs:53`, `custom_precompile_error.rs:43-52`). `burn_gateway_residual` est le **seul** site incohérent : il force `Revert` pour toute erreur → viole la règle AGENTS.md « infra/storage = 5xx/abort ».
**Fault-injection only** : le chargement vise le propre compte (déjà touché) du précompile gateway → déclencheur = faute I/O transitoire, **non contrôlable par un attaquant**, aucun témoin adversarial, **pas de mint/steal/freeze**. Sévérité = robustesse/équivalence sous faute.
**Linear** : la cause racine (≈50 sites `Revert` stringly-typés du gateway EVM non routés vers Abort) est trackée **L2-1270** (« replace stringly-typed error catch-alls with structured variants », **Todo, bloqué par L2-1290** ; L2-1290 *Done* n'a corrigé que le côté runtime Tezos). Le site `burn_gateway_residual` tomberait dans le scope de L2-1270 mais n'est pas appelé individuellement. **Fix** : utiliser `into_with_remainder(gas)` aux deux sites.

## ⚠️ Élargissement (2026-06-19) — le défaut est au niveau du HELPER, pas du seul site gateway

La portée initiale (« seul `burn_gateway_residual` contourne le bon pattern ; les ~10 autres précompiles qui utilisent `into_with_remainder` sont corrects ») est **fausse** : le helper `into_with_remainder` **lui-même** misclassifie (lentille erreurs, fresh-lens 2026-06-19).

| Sév | Item | Preuve | Impact |
|-----|------|--------|--------|
| 🟡 | **`IntoWithRemainder for EvmDbError` route 6 variantes infra/invariant en Revert** (catch-all `other =>`) | `revm/src/error.rs:50-56` : `MalformedBlockHash`, `UnexpectedBytesLength`, `InvalidBytecode` (corruption durable), `BalanceOverflow/Underflow` (invariant comptable), `CommitMismatch` → tous `Revert` au lieu d'`Abort` | un caller EVM **catche** un revert sur corruption storage / violation de solde → état partiel committé. Incohérent avec `From<EvmDbError> for TezosXRuntimeError` (`error.rs:116`) qui les route, lui, en `Storage`→abort |
| 🟡 | Décodage du **code/storage lu du durable** classé `Operation`→revert | `lib.rs:1793/1798/1810` (`Micheline::decode_raw` → `MichelineSerializationError` → catch-all `_ => CracError::Operation`, `enshrined_contracts.rs:111`) | échec de décodage d'un compte originé (corruption/skew post-migration) = revert au lieu d'abort |
| 🟡 | **`lookup_entrypoints` avale les erreurs host** en `None` → `NoSuchContract` permanent | `lib.rs:1191-1193` (`.ok()?`×3 dont `code(host).ok()?`) consommé par `mir_ctx.rs:188`, `typechecker.rs:3793` | faute I/O transitoire pendant résolution d'entrypoint (CONTRACT/TRANSFER_TOKENS) → revert « NoSuchContract » au lieu d'abort. Contraste : `big_map_get_type` (`mir_ctx.rs:200`) thread correctement l'erreur host via `?` |
| 🔵 | `DepositReceiver::to_h160().unwrap_or_default()` (latent) | `kernel/src/apply.rs:769` | mint XTZ vers `0x0` si un receiver Tezos passait par là (inatteignable aujourd'hui — branche `Ethereum` seule ; footgun de refactor) |

**Note transverse** : les catch-all `other =>` / `_ => CracError::Operation` (interdits AGENTS.md §2/§7) sont la cause structurelle : toute future variante infra est classée revert par défaut. Rendre ces matchs exhaustifs forcerait une décision de scope explicite. **Linear** : L2-1270 (Todo, bloqué) couvre la classe **côté gateway EVM** ; `IntoWithRemainder` (helper) en relève probablement, mais les sites `tezos_execution`/MIR (décodage storage, `lookup_entrypoints`) sont **hors L2-1270 et hors portée initiale de cette fiche → axes neufs**. Tous **fault-injection** (pas attaquant), 🟡/🔵.

## Candidats écartés
7 candidats réfutés (routage FailedTo*, header gas manquant, headers sur chemins d'erreur). Détail : transcript workflow `wst2c6kas`.

## Vecteurs de test
Callee renvoyant 429 vs 500 ; erreur storage en plein CRAC ; 2xx sans header gas.
