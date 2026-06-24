# 22 — Conservation de valeur cross-boundary (wei↔mutez, cap, résidu)

> **Domaine** boundary · **Sévérité max** 🔴 · **Axes** C1, E2, D4 · **Statut** ✅ OPUS — 1 finding confirmé 🔵 — **known & acceptable (décision équipe, 2026-06-18)** (passe Haiku→Opus, workflow `wz61enluu` ; 13 candidats réfutés)
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Prouver qu'aucun aller (simple ou retour) de valeur à travers le pont EVM↔Michelson ne crée, détruit hors-comptabilité ou double des fonds — via les conversions wei↔mutez↔TEZ-string et le cap de balance 2^63.

## Invariant à prouver
`Σ(balances EVM) + Σ(balances Michelson) + résidu_gateway` constant sur un bloc avec N CRACs ; et `X wei` → Michelson → EVM rend `X wei` (ou perte bornée et **documentée/rendue**).

## Modèle de menace
Troncature non rendue = perte de fonds ; convention 10^6/10^12 incohérente = mint ; balance non capée = divergence vs L1.

## Zones de code
- **kernel** : `tezosx-types/src/headers.rs:165` (`parse_tez_to_mutez` tronque >6 déc, ADR L2-1004), `format_tez_from_wei`/`format_tez_from_mutez`, `ethereum/src/wei.rs:17` (`eth_from_mutez` ×10^12 — commentaire dit 10^6), `:76` (`mutez_from_wei` strict), `:88` (`as_u64`), `runtime_gateway.rs:512` (`burn_gateway_residual`), `enshrined_contracts.rs:1249` (`dispatch_crac_call`), `account_storage.rs:113/119` (`add_balance` BigUint non capé), `lib.rs:512/535/1771` (`credit_destination_without_debiting_sender`, `receiver+amount`).
- **L1** : `tez_repr.ml` (`+?`/`−?` capés à 2^63).

## Checklist d'attaque
- [ ] Asymétrie d'encodage : sortant EVM→Mich `format_tez_from_wei` (18 déc), entrant Mich→EVM `format_tez_from_mutez` (6 déc). Conservatif ?
- [ ] Résidu de troncature (jusqu'à 10^12−1 wei/hop) : brûlé (`burn_gateway_residual` met à 0), gardé, ou rendu ? Casse-t-il l'invariant de somme ?
- [ ] Aller-retour `X wei` : `X_avant == X_après` ? Double troncature bornée et documentée ?
- [ ] Convention 1 mutez = 10^12 wei uniforme partout (`eth_from_mutez` ×10^12 vs commentaire 10^6) — pas de 10^6 résiduel.
- [ ] Deux politiques d'arrondi : `mutez_from_wei` strict (rejet si reste≠0) vs `parse_tez_to_mutez` permissif (tronque) — quel chemin (withdrawal vs CRAC) utilise lequel ?
- [ ] Overflow : amount EVM U256 > `u64::MAX` mutez → revert propre (400) vs abort (500) ?
- [ ] **Cap balance** : `BigUint` jamais capé à 2^63 ⟷ `Tez_repr` capé — solde au-delà du cap casse-t-il le round-trip Narith ou diverge-t-il du modèle L1 ?
- [ ] `credit_destination_without_debiting_sender` : pas de double arrondi entre débit EVM et crédit Michelson.
- [ ] **Invariant débit↔crédit 1:1 par site d'appel** (refinement, agent K) : chaque crédit « sans débit » a-t-il exactement un débit correspondant ailleurs (jamais 0, jamais 2) ? Tracer tous les call-sites de `credit_destination_without_debiting_sender` et prouver l'appariement.
- [ ] **Solvabilité du payeur EVM après charge-back du `consumed` cross-runtime** (refinement, agent A) : après facturation du gas callee converti, le solde du payeur peut-il devenir négatif / le burn de résidu créer une exécution gratuite ? (cf. fiche crac-depth-gas, `unwrap_or(u64::MAX)`).

## Findings confirmés

| Sév | Titre | kernel (fichier:ligne) | Scénario | Impact | Statut |
|-----|-------|------------------------|----------|--------|--------|
| 🔵 | Burn silencieux de la fraction sub-mutez sur transfert EVM→Michelson | `runtime_gateway.rs:936/812-815/986-996` · `headers.rs:165` · `lib.rs:1462/920-965` | `callMichelson` avec `msg.value` non multiple de 10¹² wei | perte déterministe < 1 mutez/appel, non bornée cumulée | ✅ **known & acceptable** (décision équipe) |

**F1 — détail.** Deux conversions wei↔mutez coexistent : `mutez_from_wei` (`ethereum/src/wei.rs:76-90`) **stricte** (rejette tout reste non nul) ; `parse_tez_to_mutez` (`tezosx-types/src/headers.rs:165-175`) **tronque** silencieusement au-delà de 6 décimales (ADR L2-1004). Sur un transfert EVM→Michelson via le runtime gateway, REVM débite le caller de la **valeur wei pleine** (`runtime_gateway.rs:936`), le montant est sérialisé pleine précision (`format_tez_from_wei`), puis le runtime Michelson le **tronque** sans erreur (`parse_tez_to_mutez`) et `cross_runtime_transfer` crédite la destination avec `skip_sender_debit=true` du **montant tronqué** (`lib.rs:1462`, `credit_destination_without_debiting_sender` `:920-965`). La fraction `value mod 10¹²` est débitée du caller mais **ni créditée ni remboursée** → détruite. La garde stricte `mutez_from_wei` n'est volontairement pas appliquée sur ce chemin (commentaire `wei.rs:71-74`).
**Témoin** : `callMichelson(dest, ep, params)` avec `msg.value = 1_500_000_500_000` wei (1.5000005 TEZ) → destination créditée 1_500_000 mutez, **500_000 wei détruits**. Reproductible pour tout `value mod 10¹² ≠ 0`.
**Fix proposé** : appliquer la politique stricte (rejet du reste non nul) **ou** rembourser le résidu sub-mutez au caller sur le chemin CRAC, comme sur le chemin withdrawal.
**Statut équipe (2026-06-18) : connu et accepté** — perte bornée à < 1 mutez/appel jugée négligeable ; pas de correctif prévu pour la RC.

## Candidats écartés
13 candidats réfutés par Opus (cap balance 2^63, overflow `as_u64`/`low_u64`, autres chemins de conversion, invariant débit↔crédit sur les chemins non-CRAC). Détail dans le transcript du workflow `wz61enluu`.

## Vecteurs de test
Property-test aller-retour wei ; CRAC avec amount à décimales fines (résidu) ; amount > u64 mutez ; solde accumulé > 2^63.
