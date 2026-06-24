# G2 — Isolation des side-effects de simulation (eth_call)

> **Domaine** kernel/boundary · **Sévérité max** 🔴 · **Axes** gap-closing (proposé, hors vote Borda) · **Statut** ✅ OPUS — **0 finding confirmé** (passe Haiku×6 → Opus×3, 2026-06-18 ; isolation saine, voir note de robustesse)
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Garantir qu'aucun chemin de simulation (`eth_call`, estimation de gas, simulation d'op, deposits synthétisés) n'écrit l'état durable, n'émet de message outbox/withdrawal, ni ne mint/origine durablement.

## Invariant à prouver
Toute exécution en mode simulation est purement read-only sur le durable : aucun `store_write`, aucun `push_withdrawal`, aucun KT1 durable, aucune mutation de solde persistée.

## Modèle de menace
Un side-effect durable depuis un chemin de simulation (gratuit, non facturé, déclenchable par RPC) = **mint/burn gratuit**, retrait forgé, origination durable, ou corruption — sans passer par le consensus.

## Zones de code
- **kernel** : `kernel/src/parsing.rs:70` (`SIMULATION_TAG = u8::MAX`), chemins `eth_call`/simulation (`evm_node_entrypoint.rs`), `runtime_gateway.rs:296` (`base_fee_per_gas == 0` en simulation), `michelson_journal.rs:165` (`Default`/`mock` op_hash zéro — cf. fiche origination), deposits synthétisés (`CracId::mock`).

## Checklist d'attaque
- [ ] Le mode simulation utilise-t-il un storage overlay/éphémère, jamais committé ? Tracer chaque `store_write`/`store_set` atteignable depuis le tag simulation.
- [ ] `send_outbox_message`/`push_withdrawal` (cf. fiche outbox) : inatteignable en simulation, ou émis dans une structure jetée ?
- [ ] Origination en simulation : `Default`/`mock` (op_hash zéro) n'écrit pas un KT1 durable (cf. fiche origination-determinism).
- [ ] `base_fee_per_gas == 0` accepté en simulation mais revert en exécution → divergence simulation/exécution (résultat de simulation trompeur, et faille si un chemin confond les deux).
- [ ] Big_maps temporaires créés en simulation : nettoyés, jamais persistés.
- [ ] Le résultat de simulation (gas estimé, valeur retournée) ne dépend pas d'un état muté par la simulation elle-même.

## Findings confirmés
**Aucun** (passe Haiku×6 → Opus×3, 2026-06-18). Tous les candidats Haiku ont été réfutés en vérif adversariale Opus — voir « Candidats écartés ». L'isolation des side-effects de simulation est **saine**, mais repose sur un invariant d'environnement non asserté dans le kernel (voir « Note de robustesse »).

| Sév | Titre | kernel (fichier:ligne) | Scénario | Impact | Statut |
|-----|-------|------------------------|----------|--------|--------|
| _(aucun)_ | | | | | |

## Candidats écartés (Haiku → réfutés par Opus)

Mécanisme commun de réfutation : **le node exécute toute simulation dans un contexte jetable** — `Evm_ro_context` charge un snapshot Irmin **read-only** du bloc committé, exécute le WASM dessus, lit l'output par insight, puis **jette l'arbre muté** (jamais re-committé). Les inputs de simulation portent le tag `SIMULATION_TAG = 0xFF` (`parsing.rs:70`), hors framing protocole, et **n'atteignent jamais l'inbox L1 réelle**. Réfs : `evm_ro_context.ml:374`, `evm_state.ml:371`, `inbox.rs:573-576`.

- **C1 — `commit_inner()` persisterait l'état EVM durable en simulation** (`revm/src/lib.rs:680`, `database.rs:42/207-238`) → **RÉFUTÉ**. Les `store_write` touchent bien `/evm/world_state/...` mais sur le **host de simulation éphémère** (node-local), détruit en fin d'invocation. Aucune mutation de la chaîne réelle.
- **C5 — asymétrie burn/outbox en simulation** → **RÉFUTÉ**. `take_withdrawals()` est appelé mais `outcome.withdrawals` est **ignoré** par `Evaluation::run` (`simulation.rs:542-561`) ; le burn EVM associé est écrit par `commit_inner` mais dans le host jeté — burn et message disparaissent ensemble. Pas d'asymétrie persistée.
- **C2 — origination KT1 avec seed zéro durable** (`simulation.rs:515`, `michelson_journal Default`) → **RÉFUTÉ**. Le seed zéro est confiné au chemin **EVM pur** (`Evaluation::run` ne fait que `revm_run_transaction`, aucune origination Michelson). La vraie simulation d'op Tezos (`evm_node_entrypoint.rs:162` `tezosx_simulate_fn`) dérive `synthetic_operation_hash(...)` (pas le seed zéro), et tourne sur l'état Irmin jeté.
- **C4 — écritures `/base/evm_simulation_result`, `/base/__simulation/result`, `/base/simulation_http_traces`** → **RÉFUTÉ (by-design)**. Canal IPC de sortie kernel↔node : `store_write(..., 0)` (offset 0 → écrasé à chaque appel), relu par insight (`simulator.ml:532`), dans l'état éphémère. Buffer volatile, pas une fuite.
- **C3 — `clear_temporary_big_maps` annulé par `revert()` → collision d'IDs big_map** (`tezos_execution/src/lib.rs:2079/1960`) → **RÉFUTÉ**. `SafeStorage` est un shadow-copy sous `/tmp` (`safe_storage.rs:22-126/190`) : création **et** nettoyage des big_maps temporaires se font sous `/tmp`, et `revert()` = `store_delete(/tmp)` les annule **tous les deux** (tout-ou-rien) ; `next_temporary_id` est réinitialisé **par batch** (`lib.rs:2033`). Rattachement `kernel-batch-and-crossruntime-revert-atomicity` : atomicité **correcte**, aucune action.
- **C6 — `base_fee=0` atteignable hors simulation** (`runtime_gateway.rs:296`) → **RÉFUTÉ**. `gas_price.rs:103-114` garantit `base_fee ≥ minimum > 0` en production ; le check `== 0` est une défense contre les harnais de test (`BlockConstants::dummy()`), pas un chemin de prod.

## ⚠️ Note de robustesse (defense-in-depth — hardening, pas une faille)

L'isolation repose **entièrement** sur un invariant d'**environnement** : (a) les inputs `0xFF` (`SIMULATION_TAG`) n'atteignent jamais un host durable réel on-chain, et (b) le node exécute la simulation dans un PVM/Irmin forké jetable. Cet invariant est respecté par construction, **mais n'est asserté par aucune garde dans le kernel** : le kernel *persisterait* l'état s'il traitait un `0xFF` sur un host réel non jeté. Reco (P3/hardening) : ajouter une garde explicite « ne jamais `commit`/`promote` si `is_simulation` » ou un `debug_assert`, et documenter l'invariant côté kernel. Signalé par 2 vérificateurs Opus indépendants.

## Vecteurs de test
`eth_call` d'un transfert/withdrawal/origination → vérifier zéro mutation durable ; simulation avec base_fee=0 puis exécution réelle.
