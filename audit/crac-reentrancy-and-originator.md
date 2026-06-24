# 24 — Reentrancy CRAC & identité de l'originator

> **Domaine** boundary · **Sévérité max** 🔴 · **Axes** C4 · **Statut** ✅ OPUS — 0 finding (14 réfutés) — workflow `wqnm8uh42`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier la cohérence d'identité et d'état sur chaînes EVM→Mich→EVM→Mich (checks-effects-interactions au passage du pont).

## Invariant à prouver
`original_source`/`tx.origin`/sender ne peuvent être usurpés ; aucun reentrancy ne permet de lire/écrire un état incohérent.

## Modèle de menace
Usurpation d'identité → vol via contrôle d'accès basé sur `tx.origin`/sender. Reentrancy → double-spend.

## Zones de code
- **kernel** : `tezosx_journal.rs:375` (`original_source` first-set-wins), `:384` (`reset_original_source` sur op backtrackée), `evm_journal.rs:63` (`cross_runtime_originator`, opcode `ORIGIN`), `:183` (`crac_tx_info`, `has_mutating |=`, régression L2-1408), `revm/src/lib.rs` (`etherlink_origin`), `runtime_gateway.rs:895` (DELEGATECALL rejeté), `:1248` (`burn_gateway_residual` lit le solde), `enshrined_contracts.rs` (`dispatch_staticcall_evm_get`).

## Checklist d'attaque
- [ ] `original_source` first-set-wins : un frame ré-entrant ne l'écrase pas. Un attaquant peut-il pré-setter `original_source` avant la vraie capture (usurper `tx.origin`) ?
- [ ] `cross_runtime_originator` (opcode ORIGIN custom) : sur revert d'un frame ré-entrant, restauré à la valeur parent ou pollué ?
- [ ] `reset_original_source` appelé sur **tous** les chemins d'échec ? Originator résiduel fuite dans l'op suivante du bloc ?
- [ ] `X-Tezos-Sender` (caller immédiat) vs `X-Tezos-Source` (originator transitif) : distinction tient sur un cycle ? Usurpation via vue ré-entrante ?
- [ ] Reentrancy classique : gateway lit solde → appelle Michelson (ré-entre EVM, modifie solde) → `burn_gateway_residual` lit un solde obsolète. CEI respecté ? burn lit le solde après retour (`runtime_gateway.rs:1248`) → re-crédité par inner-call ?
- [ ] `crac_tx_info` : autres latch bugs (read-only masquant un mutating ultérieur sur identité différente) au-delà de L2-1408.

## Findings confirmés
**Aucun.** 14 candidats réfutés par Opus : usurpation d'`original_source` (first-set-wins), restauration de l'ORIGIN au revert, reentrancy sur `burn_gateway_residual` (CEI), distinction sender/source sur cycle, latch bugs `crac_tx_info` — tous écartés.

## Candidats écartés
14 candidats réfutés. Détail : transcript workflow `wqnm8uh42`.

## Vecteurs de test
Chaîne EVM→Mich→EVM avec contrat malveillant en milieu ; reentrancy sur burn de résidu ; revert d'un frame ré-entrant.
