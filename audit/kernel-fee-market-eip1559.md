# 52 — Modèle de fee dynamique EIP-1559 (base_fee softfloat) & cohérence node↔kernel

> **Domaine** kernel · **Sévérité max** 🔴 · **Axes** fresh-lens 2026-06-19 (sous-système jamais audité) · **Statut** TODO (à passer au pipeline find→verify)

## Objectif
Auditer le **marché de fee EIP-1559 du L2** (calcul dynamique du `base_fee_per_gas` à partir d'un backlog de gas, via exponentielle softfloat), jamais couvert : les fiches `gas-*` n'auditent que les coûts d'instructions Michelson/EVM, pas le prix du gas.

## Invariant à prouver
`base_fee_per_gas` est calculé de façon **déterministe** (cross-plateforme, et **identique entre le kernel et le node OCaml** qui le recalcule hors kernel) ; aucune soustraction/multiplication de fee ne wrappe (release sans overflow-checks) ; les fees débitées == fees comptabilisées.

## Modèle de menace
- **Split-receipt / consensus** : `price_from_backlog` utilise `F64::exp` (softfloat). Si node et kernel divergent d'un ULP, les receipts (fee, base_fee) divergent. Le commentaire `fees.rs:34-42` indique que **le node calcule les DA-fees sans appeler le kernel** → surface de divergence directe.
- **Wrap (overflow-checks OFF)** : `execution_gas_used * base_fee` en `U256` non-checked ; `execution_gas_fees + total_fees - initial_total_fees` repose sur `total_fees ≥ initial_total_fees` (ceil_div) non prouvé.
- **Liveness** : `register_block` `bail!` si la BIP queue n'est pas vide.

## Zones de code
- `kernel/src/gas_price.rs:21` (`register_block`, `bail!`), `:31-36` (cap `cumulative_execution_gas` à `u64::MAX`), `:102-118` (`price_from_backlog`, `F64::exp`, `u64_to_f64_bits`).
- `kernel/src/fees.rs:34-42` (commentaire « node computes DA fees without the kernel »), `:151` (`execution_gas_used * base_fee_per_gas`), `:164` (soustraction `total_fees - initial_total_fees`).
- Node OCaml (recalcul) : `etherlink/bin_node/lib_dev/` (DA-fee, base_fee).

## Checklist d'attaque
- [ ] `F64::exp` softfloat : déterministe bit-à-bit cross-arch ? Le node OCaml utilise-t-il **exactement** la même implémentation/constantes (sinon divergence node↔kernel) ?
- [ ] `u64_to_f64_bits` (copié des compiler-builtins) : conforme et déterministe ?
- [ ] `fees.rs:151/164` : overflow `U256` / soustraction sous wrap (release) ; invariant `total_fees ≥ initial_total_fees` tenu ?
- [ ] `register_block` queue non vide : état atteignable bloquant la MAJ du prix (liveness) ?
- [ ] base_fee = 0 atteignable (cf. fiches simulation/depth-gas) → cohérence avec ce calcul.

## Findings confirmés
| Sév | Titre | kernel (fichier:ligne) | Scénario | Impact | Statut |
|-----|-------|------------------------|----------|--------|--------|
| _(à investiguer)_ | | | | | |

## Candidats écartés
_(vide)_

## Vecteurs de test
Comparer `base_fee` kernel vs node sur une série de backlogs ; balayer des gros `execution_gas_used`/`base_fee` (overflow U256) ; backlog extrême (cap u64::MAX).
