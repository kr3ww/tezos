# 26 — Marshalling de types à la frontière (Micheline ↔ ABI)

> **Domaine** boundary · **Sévérité max** 🟡 (🔴 si injection de header de confiance) · **Axes** C7 · **Statut** ✅ OPUS — 0 finding (11 réfutés) — workflow `wst2c6kas`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier l'encodage/décodage Michelson↔ABI EVM au pont (valeurs hors-domaine, perte, injection), sans panic sur input attaquant.

## Invariant à prouver
Round-trip lossless des types mappables ; tout input malformé → erreur déterministe (revert propre), jamais de panic ni de corruption de receipt.

## Modèle de menace
Body/headers malformés → abort/DoS ; valeurs hors-domaine acceptées silencieusement ; corruption de trace entrant dans le state hash.

## Zones de code
- **kernel** : `lib.rs:1439` (`parameters` → `Micheline::decode_raw`), `:640` (body vide → `Micheline::Unit`), `enshrined_contracts.rs:312/1114` (`abi_encode_address_uint256`, ERC-20), `:1124/1127` (rejet négatif/overflow uint256), `run_script_view`/`callMichelsonView`, `tezosx_journal.rs:72` (`HttpTrace` RLP, status `u16` via `u64::from_le_bytes`), `runtime_gateway.rs:199` (headers `x-tezos-*` interdits user), `:1271` (`RuntimeId::try_from`).

## Checklist d'attaque
- [ ] `parameters` brut → `decode_raw` : body malformé → revert (400) ou abort (500) ? Pas de panic.
- [ ] Body vide → `Unit` : un contrat attendant autre chose reçoit Unit silencieusement.
- [ ] ABI sortant : tous les chemins int Michelson→uint256 rejettent négatif et overflow ?
- [ ] `callMichelsonView` : round-trip Micheline→bytes ABI lossless ; type non-mappable → erreur déterministe.
- [ ] Champs numériques de headers bornés (`X-Tezos-Source-Runtime` tag u8, gas).
- [ ] `HttpTrace` status `u16` via `u64::from_le_bytes` tronqué — status > u16 corrompt la trace (impact consensus si dans le state hash) ?
- [ ] Garde headers `x-tezos-*` case-insensitive sur 8 octets : `X-Tezos` (sans tiret) ou unicode-lookalike passe-t-il ? (lien fiche 29)

## Findings confirmés
**Aucun.** 11 candidats réfutés par Opus : décodage de params malformés (pas de panic, erreur déterministe), body vide→Unit, bornes ABI int→uint256 (rejet négatif/overflow), round-trip vue + `HttpTrace` status u16 — tous écartés.

## Candidats écartés
11 candidats réfutés. Détail : transcript workflow `wst2c6kas`.

## Vecteurs de test
Roundtrip property-tests Micheline↔ABI ; fuzzing body/headers ; int négatif/overflow vers uint256 ; status HttpTrace > u16.
