# 21 — Atomicité du revert : batch & cross-runtime (dual snapshot)

> **Domaine** kernel · **Sévérité max** 🔴 · **Axes** C2, C3, D6 · **Statut** ✅ OPUS — 0 finding (19 réfutés ; atomicité vérifiée saine) — workflow `wp2utzn2v`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier que tout échec (op de batch, FAILWITH, CRAC) reverte **intégralement** l'état durable ET l'état en mémoire (journaux EVM/Michelson) des deux runtimes, sans fuite ni double application. Inclut la complétude de la couverture du snapshot.

## Invariant à prouver
Sur revert, l'état des deux runtimes revient **exactement** au pré-call ; rien de committé d'un côté ; le snapshot couvre **tout** l'état mutable.

## Modèle de menace
Rollback incomplet/hybride = fonds verrouillés/dupliqués, état orphelin, et **split si non-déterministe**. Pilier de la sûreté Tezos X.

## Zones de code
- **kernel** : `tezosx_journal.rs:277-297` (`global_commit`/`global_revert` : EVM infaillible puis Michelson faillible via `store_*`), `michelson_journal.rs:356/397/418/440/504` (`commit_frame`/`revert_frame`/`origination_index` rollback/`store_copy`/`store_move`), `lib.rs:1443/1462/1477/1500` (`cross_runtime_transfer` checkpoint/commit/revert, `skip_sender_debit`), `:1867/1935/1939` (`SafeStorage`, `journal.evm.clear()`, `reset_original_source`), `:2079` (`clear_temporary_big_maps`), `:2088` (`apply_batch`).

## Checklist d'attaque
- [ ] `global_revert` : EVM reverté puis `revert_frame` (faillible) — si `revert_frame` échoue, état hybride (EVM reverté, Michelson partiel). Que devient le `?` ?
- [ ] `global_commit` : commit Michelson faillible **après** commit EVM → divergence sur faillite partielle. Ordre « immaterial » sûr ?
- [ ] **Couverture du snapshot** : `cross_runtime_transfer` snapshotte `tc_ctx.context.path()` (= `/tez/tez_accounts`). Couvre-t-il balances + storage contrat + **big_maps** (`/big_map/<id>`) + delegation + counters + KT1 originés ? Un CRAC modifiant un big_map hors sous-arbre = rollback incomplet.
- [ ] Big_maps temporaires : seed `next_temp_id=−1` (`lib.rs:689`) — un seed non-négatif fuiterait dans le durable.
- [ ] Originations dans un CRAC reverté : KT1 enfant écrit hors snapshot ? Rollback d'`origination_index` libère l'index mais efface-t-il code/storage du KT1 ?
- [ ] `skip_sender_debit=true` : sender débité côté EVM — si frame Michelson revert mais débit EVM non reverté → fonds détruits.
- [ ] Côté EVM : `LayeredState` capture storage + balance + nonce + code + selfdestruct + logs ? Logs `CrossRuntimeCallSent` d'un frame reverté retirés (REVM commit inconditionnel des writes précompile `runtime_gateway.rs:914`) ?
- [ ] `SafeStorage.revert()` ne touche pas le journal REVM mémoire → toute structure mémoire mutée (origination_nonce, big_maps temp) annulée manuellement et idempotente ?
- [ ] `apply_fee_refund` **hors** transaction (`lib.rs:1946`) : échec à mi-refund (BlockAbort) → état cohérent ? refund rejoué au retry ?
- [ ] Snapshots imbriqués : `snapshot_watermark+1`, `pop()` — off-by-one laissant un snapshot orphelin / index brûlé réutilisé ?
- [ ] `clear_temporary_big_maps` en échec ne fait que logger (`lib.rs:2079`) → big_map temp fuité pollue le state suivant.
- [ ] **Atomicité durable inter-op sur abort mi-batch** (refinement, agent K) : au-dessus du journal de frame, si le batch avorte au milieu, la persistance durable des ops déjà appliquées est-elle entièrement revertée ou re-rejouable (persistance partielle observable / rejouée au retry de bloc) ?

## Findings confirmés
**Aucun.** 19 candidats réfutés par Opus : couplage commit/revert dual (faillite partielle), couverture du sous-arbre snapshotté, revert de l'état en mémoire (journal EVM/nonces/big_maps temp), `apply_fee_refund` hors-tx, snapshots imbriqués (off-by-one) — tous écartés. Atomicité jugée correcte.

## Candidats écartés
19 candidats réfutés. Détail : transcript workflow `wp2utzn2v`.

## Vecteurs de test
E2E : CRAC qui FAILWITH après mutation big_map ; revert après débit EVM ; commit Michelson forcé à échouer ; batch avec échec intermédiaire ; originations imbriquées reverties.
