# 33 — Mapping d'adresses & collisions d'alias (identité)

> **Domaine** boundary · **Sévérité max** 🔴 · **Axes** C6, E7 · **Statut** ✅ OPUS — 0 finding (19 réfutés) — workflow `wmqmyak3c`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Garantir que le mapping d'adresses L2(EVM)↔Michelson(KT1/tz) est bijectif, déterministe et non usurpable (collision = vol/mélange de fonds).

## Invariant à prouver
`compute_alias` est injective dans les deux sens ; deux adresses natives distinctes ne dérivent jamais le même alias ; pas de classification contradictoire selon le sens.

## Modèle de menace
Collision/usurpation d'alias = vol de fonds destinés à un tiers ; back-stop code-presence détourné.

## Zones de code
- **kernel** : `tezosx-interfaces/src/lib.rs:96/261` (`compute_alias`), `:204-218` (`read_origin`, back-stop code-presence, EIP-7702), `:253` (`translate_original_source`), `:62/83/153-158` (ensure_alias, legacy branch), `tezosx-types/src/lib.rs:153` (`canonicalize_native_address`), `Classification`/`Origin`, `runtime_gateway.rs:355` (`canonicalize_native_address`), `:380` (`dispatch_resolve_address`), `:455` (`compute_alias`), `:1281/1283` (`pending_alias_origin` overlay), `:1471` (BLOCKER historique target/source), `tezosx-tezos-runtime/src/alias_forwarder.rs`, `lib.rs:670` (`NULL_PKH` comme SOURCE de tout CRAC), `layered_state.rs`.

## Checklist d'attaque
- [ ] **Injectivité** `compute_alias` : deux adresses EVM (20 o) distinctes → même KT1 alias (collision blake2b-160 tronqué) ? Dérivation injective EVM↔Michelson ?
- [ ] Back-stop code-presence : compte EVM non-classifié **avec bytecode** réputé Native. Déployer du bytecode à une adresse qui est en réalité un alias Michelson → usurper Native (EIP-7702 SET_CODE) ?
- [ ] `canonicalize_native_address` : deux formes (checksum vs lowercase) résolvent au même alias partout ? Non-canonicalisation → contournement de contrôle d'accès / double-comptage.
- [ ] `pending_alias_origin` overlay consulté avant le durable : classification staged dans un frame reverté reste visible (overlay sous le checkpoint LayeredState) ?
- [ ] `compute_alias(target_runtime)` : tous les call-sites passent le bon runtime (BLOCKER historique `:1471`) ?
- [ ] Matérialisation d'alias : forcer la création d'un alias sur une adresse arbitraire (squat d'adresse future) ?
- [ ] `NULL_PKH` SOURCE de tout CRAC : contrats checkant SOURCE → confusion d'autorisation ?
- [ ] Identité transitive `X-Tezos-Source-Runtime` sur EVM→Mich→EVM : chaîne forgée présentant une identité falsifiée (« vient d'Ethereum-native ») ?
- [ ] Reclassification d'un compte legacy vers une mauvaise identité.

## Findings confirmés
**Aucun.** 19 candidats réfutés par Opus : injectivité de `compute_alias`, back-stop code-presence / EIP-7702, canonicalisation d'adresse, overlay `pending_alias_origin` sous revert, squat / `compute_alias(target_runtime)`, `NULL_PKH` comme SOURCE — tous écartés.

## Candidats écartés
19 candidats réfutés. Détail : transcript workflow `wmqmyak3c`.

## Vecteurs de test
Property-test injectivité `compute_alias` ; bytecode déployé sur alias Michelson ; adresse en casse mixte ; alias staged dans frame reverté.
