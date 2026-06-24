# 58 — Intégrité de la file chaînée on-disk (delayed inbox / deposits)

> **Domaine** kernel · **Sévérité max** 🟡 · **Axes** fresh-lens 2026-06-19 · **Statut** TODO (lentille Idempotence/Chaos Monkey)

## Objectif
Auditer l'**intégrité structurelle** de la file doublement chaînée en durable storage (`linked_list.rs`), primitive sous-jacente au delayed inbox et à la queue de deposits. Les fiches delayed-inbox auditent la **politique** (timeout/flush), pas la **structure**.

## Invariant à prouver
head/tail toujours cohérents ; pas de pointeur next/prev pendant ; insertion/suppression atomique face à un reboot ; pas de maillon orphelin ni de boucle.

## Modèle de menace
Corruption / freeze : pointeurs désynchronisés ou suppression partielle interrompue par reboot → maillon orphelin = tx/fonds **gelés** dans la file, ou boucle infinie au parcours (liveness).

## Zones de code
- `kernel/src/linked_list.rs` (982 l.) : insert/remove/iterate, pointeurs next/prev en durable storage, gestion head/tail.
- Consommateurs : `kernel/src/delayed_inbox.rs`, queue de deposits.

## Checklist d'attaque
- [ ] Insertion/suppression : atomique ? un reboot à mi-opération laisse-t-il head/tail cohérents (pas de pointeur pendant) ?
- [ ] Suppression du milieu : next/prev des voisins recâblés atomiquement ?
- [ ] Parcours : terminaison garantie (pas de cycle possible via corruption) ?
- [ ] Maillon orphelin : un nœud non référencé reste-t-il en storage (fuite / fonds gelés) ?

## Findings confirmés
| Sév | Titre | kernel (fichier:ligne) | Scénario | Impact | Statut |
|-----|-------|------------------------|----------|--------|--------|
| _(à investiguer)_ | | | | | |

## Candidats écartés
_(vide)_
