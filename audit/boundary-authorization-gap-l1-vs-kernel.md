# 30 — Gap d'autorisation : checks L1 (apply.ml/validate.ml) absents du kernel

> **Domaine** boundary · **Sévérité max** 🔴 · **Axes** E5 · **Statut** ✅ OPUS — 0 finding de sûreté ; 1 🔵 divergence de conformité **déjà connue** (Linear L2-563, Backlog) ; 17 réfutés (workflow `wp2utzn2v`, 2026-06-18)
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.
> **Fichier-pivot transversal** : référencé par les `crac-*` et la fiche 19. Inventaire des checks **absents** (vs fiche 19 = comportement des checks présents).

## Objectif
Identifier systématiquement les contrôles que `apply.ml`/`validate.ml` (référence L1) effectuent mais que le kernel Tezos X **omet** ou implémente différemment.

## Invariant à prouver
Tout check de sécurité/validité présent dans `validate.ml` + `apply.ml` a un équivalent dans le kernel (ou son absence est justifiée et sûre).

## Modèle de menace
Un check d'autorisation manquant = **opérations non autorisées appliquées** (vol, double-spend, état invalide).

## Zones de code
- **kernel** : `tezos_execution/src/validate.rs` (tout), `tezos_execution/src/storage_fees.rs`, `tezosx-tezos-runtime/src/lib.rs:342` (`ZERO_SIGNATURE`), CRAC synthétique (`counter:0`, `null_pkh`).
- **L1** : `src/proto_alpha/lib_protocol/validate.ml`, `apply.ml`.

## Checklist d'attaque (matrice check-par-check)
- [ ] Construire la **table de correspondance** : chaque check de `validate.ml`/`apply.ml` → présent/absent/différent côté kernel.
- [ ] `check_gas_limit` vs constante protocole, balance suffisante (allocated), reveal obligatoire avant 1ʳᵉ op.
- [ ] **Frontière op signée vs synthétique** : ops CRAC = `ZERO_SIGNATURE` + `null_pkh` + counter:0 → étanche ? Une op synthétique peut-elle être injectée depuis l'inbox **sans** passer par le gateway ? (lien fiches 29, 31)
- [ ] Reveal de clé : compte non-révélé agissant comme source CRAC ?
- [ ] Gas limit max par op/bloc : `X-Tezos-Gas-Limit` accepte jusqu'à `u64::MAX` (`headers.rs:349`) — dépasse-t-il le plafond protocole ? Re-borné par le serve Michelson ?
- [ ] Autorité du SENDER Michelson en CRAC : peut-il appeler un contrat qui transfère **son** solde sans y avoir droit ?
- [ ] Storage fees/burn : `storage_fees.rs` vs comptabilité L1 (storage gratuit côté kernel ?).

## Findings confirmés
**Aucun défaut de sûreté.** La matrice de checks (counter, fee `checked_sub`, signature, reveal, gas) a été passée au crible : 17 candidats réfutés, soldes bornés, compteur monotone (pas de rejeu/double-dépense). 1 divergence de **conformité** (pas de sûreté) consignée ci-dessous.

## Divergences de conformité (incertain / 🔵 — pas de défaut de fonds)

| Sév | Titre | kernel | L1 | Impact | Statut |
|-----|-------|--------|----|--------|--------|
| 🔵 | Pas de re-check d'allocation/`emptiable` par op de batch **après frais** | `validate.rs:152-157/185-189/312-323` (allocation vérifiée 1×, `checked_sub` échoue seulement si négatif) | `validate.ml` `check_contents` + `contract_storage.ml` `simulate_spending`/`should_keep_empty_implicit_contract` (rejette `Empty_implicit_contract`) | kernel **accepte** une op de batch d'un compte vidé à 0 par les frais ; L1 **rejette** le batch | ⚠️ **CONNU : Linear [L2-563](https://linear.app/tezos/issue/L2-563) (Backlog, P0, bloqué par L2-438)** |

**Détail.** Pour un batch `[Op1 dont fee == solde total de A ; Op2]`, L1 désalloue A après Op1 et rejette Op2 (`Empty_implicit_contract`) ; le kernel l'accepte. **Aucun mint/steal/freeze/corruption** : le solde ne peut pas devenir négatif (`checked_sub`), le compteur reste monotone. C'est une divergence d'ensemble d'opérations acceptées, pas un défaut de sûreté. Le kernel étant l'autorité unique de Tezlink, l'impact pratique est faible (note du ticket : « moot point unless fees are 0 »). **Connu et tracké L2-563** (ouvert, bloqué par L2-438 *Counter starts at global counter*).

## Candidats écartés
17 candidats réfutés (plafond gas_limit, étanchéité op synthétique vs inbox, autorité SENDER CRAC, reveal). Détail : transcript workflow `wp2utzn2v`.

## Vecteurs de test
Diff fonction-par-fonction validate.ml ↔ validate.rs ; op synthétique forgée via inbox ; gas_limit = u64::MAX.
