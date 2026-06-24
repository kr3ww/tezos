# 53 — Primitive snapshot / keyspace / SafeStorage (fondation de l'atomicité)

> **Domaine** kernel · **Sévérité max** 🔴 · **Axes** fresh-lens 2026-06-19 (primitive jamais auditée en propre) · **Statut** TODO (à passer au pipeline find→verify)

## Objectif
Auditer la **primitive bas-niveau** de snapshot/restore de keyspaces en durable storage, qui sous-tend TOUTE l'atomicité (revert de batch #6/#21, isolation simulation #9, flush outbox #12). Ces fiches consomment la primitive mais ne l'auditent pas.

## Invariant à prouver
`start`/`commit`/`revert`/`savepoint`/`resume` sont atomiques et idempotents face à un reboot à n'importe quel point ; un crash entre deux étapes laisse un état recoverable et cohérent (pas de double-revert, pas de backup orphelin).

## Modèle de menace
- **Corruption / steal** : `resume` (`snapshot.rs:141`) ré-attache au backup depth-0 sur présence du marker `/in_progress`. Un crash **entre** `restore_root` et `meta.clear()` dans `revert` (`snapshot.rs:217-218`) → un `resume` ultérieur ré-applique-t-il un revert sur un état déjà reverté ?
- **Panic / liveness** : `snapshot.rs:130` `meta.set(...).expect("tiny value")` (panic si storage plein) ; `keyspace.rs:18-23` mappe des `RuntimeError` vers `unreachable!` en pariant sur la validation `Name`/`Key` — un `unreachable!` atteint = panic.
- **State root** : `EMPTY_TREE_HASH` hardcodé (`keyspace.rs:14`) lie le state-root à une constante Irmin.

## Zones de code
- `runtime/src/snapshot.rs` (689 l. : `start`/`commit`/`revert`/`savepoint`/`resume`, `:130 expect`, `:141 resume`, `:217-218 revert`).
- `runtime/src/keyspace.rs` (487 l. : `:14 EMPTY_TREE_HASH`, `:18-23 unreachable!`).
- `runtime/src/safe_storage.rs` (413 l. : wrapper `/tmp` shadow, `safe_path`, `revert = store_delete(/tmp)`).

## Checklist d'attaque
- [ ] Recovery post-reboot : crash à chaque étape de `revert`/`commit`/`resume` → état cohérent ? double-revert possible ?
- [ ] Backups imbriqués (savepoint) : off-by-one, backup orphelin, depth mal géré ?
- [ ] `expect`/`unreachable!` atteignables depuis un input ou un état durable (storage plein, Name/Key inattendu) → panic = liveness.
- [ ] `EMPTY_TREE_HASH` : valeur correcte vs Irmin réel ; un keyspace vide produit-il bien ce hash ?
- [ ] Interaction avec la migration (#7) : snapshot pendant migration.

## Findings confirmés
| Sév | Titre | kernel (fichier:ligne) | Scénario | Impact | Statut |
|-----|-------|------------------------|----------|--------|--------|
| _(à investiguer)_ | | | | | |

## Candidats écartés
_(vide)_

## Vecteurs de test
Harness reboot forcé à chaque frontière de snapshot (start/commit/revert/resume) ; storage plein sur `meta.set` ; savepoints imbriqués.
