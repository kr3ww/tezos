# 08 — Modèle arithmétique du gas (milligas)

> **Domaine** mir-vs-proto · **Sévérité max** 🔴 · **Axes** B1 · **Statut** ✅ OPUS — 0 finding (12 réfutés) — workflow `wypa9o05n`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier que le compteur de gas mir (`u32` milligas) reproduit la sémantique `Saturation_repr` de L1 (62 bits saturants) : bornes, overflow, distinction OutOfGas vs CostOverflow.

## Invariant à prouver
Pour toute séquence de coûts, mir et L1 atteignent OutOfGas sur exactement les mêmes inputs (et continuent/saturent identiquement sinon).

## Modèle de menace
Un overflow `u32` sur une formule paramétrique (grand input) → `OutOfGas` côté mir alors que L1 **sature mais continue** → résultat divergent → split.

## Zones de code
- **L1** : `saturation_repr.ml` (`may_saturate`, sature à `2^62−1`), `gas_limit_repr.ml:198` (`atomic_step_cost`), `local_gas_counter.ml:87` (`consume_opt`).
- **mir** : `gas.rs:12` (`Option<u32>`), `Gas::consume` (`checked_sub` → OutOfGas), `AsGasCost::as_gas_cost` (`Checked<u64>`→`u32`, échec si `>u32::MAX`), `:64` (`DEFAULT_GAS_AMOUNT=1_040_000`).

## Checklist d'attaque
- [ ] Plafond : `u32` (~4.29e9 mg) vs `2^62−1` (~4.6e18 mg). Une formule qui sature côté L1 sans OOG immédiat diverge-t-elle de mir (CostOverflow/OutOfGas) ?
- [ ] `consume` mir = `checked_sub` → OutOfGas sur underflow ⟷ comportement L1.
- [ ] `as_gas_cost` : `u64→u32` échoue si `>u32::MAX` ; L1 ne tronque jamais à 32 bits.
- [ ] Absence de `scaling_factor` mir : confirmer que les constantes mir sont bien en milligas (pas de scaling manquant).
- [ ] `DEFAULT_GAS_AMOUNT ×1000` vs cap L1 par opération.
- [ ] Panic post-exhaustion mir (accès gas après OOG) — atteignable depuis un input ?

## Findings confirmés
**Aucun.** 12 candidats réfutés par Opus : plafond u32 vs saturation 62-bit, troncature `as_gas_cost`, underflow/panic `consume` post-exhaustion, arrondis milligas bout-en-bout — tous écartés (pas de divergence inter-nœuds atteignable).

## Candidats écartés
12 candidats réfutés. Détail : transcript workflow `wypa9o05n`.

## Vecteurs de test
Formule paramétrique avec input proche de `u32::MAX` mg ; séquence de coûts saturant à `2^62`.
