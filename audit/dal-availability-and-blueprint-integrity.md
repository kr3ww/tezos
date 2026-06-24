# N7 — Disponibilité DAL & intégrité des blueprints

> **Domaine** boundary/kernel · **Sévérité max** 🔴 · **Axes** S2+S3 (lentille séquenceur/DAL) · **Statut** ✅ OPUS — 1 finding 🔵 NOUVEAU (fuite chunks orphelins) ; 15 réfutés — workflows `wl1nzgjww`/`w1voyx3c2`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous. La DAL n'était couverte par aucune fiche.

## Objectif
Vérifier que les données importées via DAL sont réellement disponibles/attestées, et que le stockage des blueprints ne permet ni équivocation ni divergence kernel↔EVM-node.

## Invariant à prouver
Un slot DAL n'est consommé que s'il est attesté et son `published_level` assez ancien ; les chunks importés sont authentifiés ; un blueprint donné `(number, chunk_index)` a une sélection déterministe non équivoque.

## Modèle de menace
Le chemin DAL **legacy** (`parse_dal_slot_import_signal`, `parsing.rs:426-482`) ne valide QUE l'appartenance du `slot_index` à la config + la signature séquenceur — **aucun contrôle que `published_level` soit attesté** ; les chunks sont parsés **non signés**. → **trou de data-availability** (données non disponibles consommées = fork/blocage). Et `store_sequencer_blueprint` (`blueprint_storage.rs:311-326`) est last-writer-wins sur `(number, chunk_index)` sans détection d'équivocation, inbox et DAL écrivant au même emplacement → divergence kernel/EVM-node.

## Zones de code
- **kernel** : `parsing.rs:426-482` (`parse_dal_slot_import_signal` legacy, pas de check d'attestation), `parsing.rs:945-1007` (réf : chemin `DalAttestedSlots` qui filtre par attestation+whitelist), `reveal_dal_page`, `blueprint_storage.rs:311-326` (`store_sequencer_blueprint` last-writer-wins, réécrit `nb_chunks`), `parsing.rs:344-347` (exige réplication exacte côté EVM node), `disable_legacy_dal_signals`.

## Checklist d'attaque
- [ ] Chemin DAL legacy : `published_level` vérifié assez ancien pour être attesté ? Sinon données non disponibles.
- [ ] Chunks DAL importés : authentifiés/signés ?
- [ ] `disable_legacy_dal_signals` : activé en prod sur la cible RC ? Sinon le trou est ouvert.
- [ ] `store_sequencer_blueprint` : détection d'équivocation (deux blueprints différents pour le même `(number, chunk_index)`) ? Sélection déterministe inbox vs DAL ?
- [ ] Réécriture `nb_chunks` à chaque chunk : un chunk malveillant peut-il réduire/altérer le compte ?
- [ ] Cohérence stricte kernel ↔ EVM node sur la sélection (`parsing.rs:344`).

## Findings confirmés

| Sév | Titre | kernel (fichier:ligne) | Scénario | Impact | Statut |
|-----|-------|------------------------|----------|--------|--------|
| 🔵 | Fuite de chunks de blueprint orphelins si `nb_chunks` réduit | `blueprint_storage.rs:987` (`delete_blueprint` itère `0..nb_chunks` courant) · `:319` (nb_chunks réécrit par chunk) · `:1008-1014` (`clear_all_blueprints` n'efface pas) | un blueprint reçoit (nb_chunks=5, idx=4) puis (nb_chunks=2, idx=0) → chunks ≥2 jamais supprimés | storage leak (pas de fonds), déclenchable par le séquenceur | **NOUVEAU (Linear : NON TROUVÉ ; adjacent L2-1395 = autre bug)** |

**Détail.** `delete_blueprint` ne supprime que `0..nb_chunks` (valeur courante) + les clés generation/nb_chunks — pas de `store_delete` récursif du sous-arbre ; `clear_all_blueprints` n'incrémente qu'un compteur de génération. Si `nb_chunks` est réduit, les chunks d'indices supérieurs restent orphelins à jamais sous `/evm/blueprints/<n>/<idx>`. Pas de corruption de lecture (après delete, `blueprint_exists` est faux). **Impact** : croissance durable non bornée (classe freeze-of-bytes), déclenchable uniquement par le séquenceur (de confiance) ou un slot DAL qu'il publie. **Fix** : `store_delete` récursif du sous-arbre blueprint.

## Candidats écartés
15 candidats réfutés (DAL legacy attestation, flag disable_legacy, équivocation blueprint). Détail : transcripts `wl1nzgjww`/`w1voyx3c2`.

## Vecteurs de test
Slot DAL legacy avec `published_level` récent non attesté ; chunk non signé ; deux blueprints concurrents même `(number,chunk)`.
