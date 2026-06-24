# N9 — EVM : sémantique EIP-7702 (délégation de code)

> **Domaine** kernel/EVM · **Sévérité max** 🔴 · **Axes** E3 (lentille EVM/revm) · **Statut** ✅ OPUS — 0 finding (11 réfutés) — workflow `wst2c6kas`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous. Complète `boundary-address-mapping-and-aliasing` (classification) par l'angle **sémantique EVM 7702**.

## Objectif
Vérifier la cohérence entre la délégation de code utilisateur (auth-list EIP-7702) et l'écriture forcée du code de désignation du forwarder d'alias.

## Invariant à prouver
Une délégation 7702 utilisateur et le `set_code_with_hash` forcé du forwarder ne s'écrasent pas mutuellement ; la validation chain_id de l'auth-list est correcte (pas de wildcard non voulu).

## Modèle de menace
Deux écritures de code de délégation coexistent (auth-list user vs `set_code_with_hash` du désignateur AliasForwarder) → risque d'**écrasement/redirection du forwarder** (détournement d'identité/fonds), ou d'une délégation acceptée cross-chain (chain_id wildcard 0).

## Zones de code
- **kernel** : `revm/src/` (traitement auth-list 7702, `set_code_with_hash` du forwarder AliasForwarder), validation chain_id de l'auth-list, interaction avec `read_origin`/classification (cf. fiche aliasing).

## Checklist d'attaque
- [ ] Ordre/priorité entre délégation user (7702) et code de désignation forcé du forwarder : qui gagne ? écrasement ?
- [ ] Une délégation user peut-elle rediriger un alias-forwarder vers du code attaquant ?
- [ ] Validation chain_id de l'auth-list : wildcard 0 accepté → rejeu cross-chain de l'autorisation ?
- [ ] Interaction avec la classification Native/Alias (cf. `boundary-address-mapping-and-aliasing`) : 7702 SET_CODE sur une adresse alias.
- [ ] Nonce de l'auth (anti-rejeu de la délégation elle-même).

## Findings confirmés
**Aucun.** 11 candidats réfutés par Opus : auth-list 7702 vs `set_code_with_hash` du forwarder, détournement de délégation, validation chain_id (wildcard 0), 7702 SET_CODE sur une adresse alias — tous écartés.

## Candidats écartés
11 candidats réfutés. Détail : transcript workflow `wst2c6kas`.

## Vecteurs de test
7702 SET_CODE sur une adresse alias-forwarder ; auth-list chain_id=0 ; délégation user + désignation forwarder concurrentes.
