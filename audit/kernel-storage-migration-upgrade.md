# G1 — Migration / upgrade du storage kernel

> **Domaine** kernel · **Sévérité max** 🔴 · **Axes** gap-closing (proposé, hors vote Borda) · **Statut** ✅ OPUS — 0 finding propre migration (13 réfutés ; 2 re-découvertes connues #13/#41) — workflow `wt5inbo7w`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier que le passage de version de storage exécuté au premier bloc post-upgrade (la RC bump quasi certainement `STORAGE_VERSION`) ne corrompt pas l'état, est déterministe, idempotent et atomique (pas de migration à moitié appliquée).

## Invariant à prouver
La migration `V(n-1) → Vn` transforme l'état de façon déterministe et complète ; un kernel rebooté en pleine migration reprend sans double-appliquer ni sauter ; l'état post-migration est byte-identique sur tous les nœuds.

## Modèle de menace
Une migration non déterministe / partielle / non idempotente = **corruption du state root au 1er bloc post-upgrade** → fork immédiat du rollup, ou blocage (liveness). Risque structurellement maximal pour une RC.

## Zones de code
- **kernel** : `kernel/src/migration.rs` (`STORAGE_VERSION`, ex. V61, fonctions de migration), point d'appel au démarrage de bloc (`kernel/src/lib.rs`/`block.rs`), `storage.rs` (layout), interaction avec `SafeStorage` (atomicité).

## Checklist d'attaque
- [ ] Déterminisme : la migration n'itère aucune structure non ordonnée (HashMap, cf. fiche nondeterminism) pour réécrire des paths.
- [ ] Atomicité : la migration est-elle dans une transaction `SafeStorage` ? Un reboot à mi-migration → reprise propre (idempotente) ou état hybride V(n-1)/Vn ?
- [ ] Idempotence : ré-exécuter la migration (retry de bloc) ne double-transforme pas (ex. ré-encoder un solde déjà ré-encodé).
- [ ] Complétude : tous les paths affectés par un changement d'encodage (cf. fiche durable-storage-state-root, Narith) sont migrés ; pas de path orphelin lu avec le nouveau décodeur.
- [ ] Versioning : le numéro de version est lu/écrit correctement ; pas de skip ni de re-run si déjà à Vn.
- [ ] Gas/temps : la migration sur un gros état tient dans les limites d'un bloc (sinon liveness — migration tronquée).
- [ ] Compat descendante : un état Vn lu par du code attendant V(n-1) (rollback de kernel) — comportement défini ?

## Findings confirmés
**Aucun finding propre à la migration.** 13 candidats réfutés (déterminisme de la migration, atomicité/idempotence sous reboot, complétude/versioning, budget de bloc). _(NB : les sondes ont re-surfacé 2 findings déjà connus, hors périmètre migration : le receipt `big_map_diff` optimized_legacy → [bigmap-key-encoding-consistency](bigmap-key-encoding-consistency.md) #13, et le lambda non normalisé → [vm-pack-unpack-typing](vm-pack-unpack-typing.md) #41. Non re-comptés ici.)_

## Candidats écartés
13 candidats réfutés. Détail : transcript workflow `wt5inbo7w`.

## Vecteurs de test
Reboot kernel à mi-migration ; double-run de migration ; gros état (timeout bloc) ; path encodé V(n-1) lu après bump.
