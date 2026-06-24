# 10 — Structure de composition des coûts (alloc vs synthesized)

> **Domaine** mir-vs-proto · **Sévérité max** 🔴 · **Axes** B3 · **Statut** ✅ OPUS — 0 finding (5 réfutés) — workflow `wypa9o05n`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
L1 alpha a scindé chaque modèle de coût en `_alloc` + `_synthesized` (souvent `max`/`add`). Vérifier comment mir réconcilie cette dualité, qui fond souvent les deux en une formule unique.

## Invariant à prouver
Sur **toute la plage d'inputs** (pas seulement aux bornes), le coût composé L1 (`max`/`add` de 2 sous-modèles) égale la formule mir.

## Modèle de menace
Modèle structurellement différent (un terme vs `max` de deux) → divergence sur des **plages entières** d'inputs, avec un point de croisement (alloc domine petits inputs, synthesized domine grands) que la formule unique mir ne peut pas reproduire → split.

## Zones de code
- **L1** : `michelson_v1_gas.ml` (composition `max`/`add` — pas dans le `generated`), `michelson_v1_gas_costs_generated.ml:1407/1422` (`IDupN_alloc/_synthesized`), `:1064/1072/1079` (`ICompare*`), `:3392-3396` (`IUnpack_alloc/_synthesized`).
- **mir** : `gas.rs::dupn` (flat 840), `:815` (`compare`, formule unique `(w>>5)+(w>>6)+(w>>8)+85`), `:1297-1320` (commentaire « micheline_encoding couvre l'alloc pour PACK uniquement »).

## Checklist d'attaque
- [ ] `IDupN` : L1 `max(time, alloc)` ⟷ mir flat 840 — point de croisement ?
- [ ] `ICompare` : L1 `_alloc` + `_synthesized` ⟷ mir formule unique.
- [ ] `IUnpack` : L1 `alloc=10 + synthesized=280` ⟷ mir flat 140.
- [ ] Identifier toutes les instructions où L1 compose 2 sous-modèles mais mir n'en a qu'un → lister les plages d'inputs où ça diverge.
- [ ] Confirmer que `_alloc` n'est généralisé chez mir qu'au PACK (via micheline_encoding) et pas ailleurs.

## Findings confirmés
**Aucun.** 5 candidats réfutés par Opus : composition alloc+synthesized, terme d'allocation manquant (DUP/PUSH/CONS), modèle DupN/GetN flat — écartés (re-benchmark intentionnel, pas de sous-facturation exploitable atteignant un DoS mémoire).

## Candidats écartés
5 candidats réfutés. Détail : transcript workflow `wypa9o05n`.

## Vecteurs de test
Balayage d'inputs autour du point de croisement alloc/synthesized pour DupN, Compare, Unpack.
