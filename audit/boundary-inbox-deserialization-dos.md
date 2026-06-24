# 32 — Bornes de désérialisation de l'inbox (DoS)

> **Domaine** boundary · **Sévérité max** 🟡 · **Axes** E4 · **Statut** ✅ OPUS — 0 finding (14 réfutés) — workflow `wm3199xfx`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier que toute donnée venant de l'inbox L1 (entièrement attaquant-contrôlée) est bornée avant allocation/traitement — pas de DoS mémoire/CPU, pas de panic.

## Invariant à prouver
Toute allocation/récursion dérivée d'un input inbox est bornée par une constante explicite.

## Modèle de menace
DoS séquenceur (wedge block production) via message malformé/géant ; amplification cross-hop.

## Zones de code
- **kernel** : `kernel/src/parsing.rs:229` (`parse_new_chunked_transaction`), `:559` (`parse_multi_runtime_chunk`), `:349` (`MAXIMUM_NUMBER_OF_CHUNKS`), `:84` (`MAX_SIZE_PER_CHUNK`), `:426` (`parse_dal_slot_import_signal`, limite implicite), `:70` (`SIMULATION_TAG`), `bridge.rs:281/293` (`Deposit::try_parse`, `to_bytes_le`/`as_u64`), `tezosx-types/src/lib.rs:55` (`MAX_CRAC_DEPTH=128`), `tezosx-interfaces/src/headers.rs` (`require_str`).

## Checklist d'attaque
- [ ] `nb_chunks` borné (`MAXIMUM_NUMBER_OF_CHUNKS`) — et le contenu de chaque chunk ? `Vec` dimensionné par un champ longueur attaquant ?
- [ ] `MAX_SIZE_PER_CHUNK` appliqué partout ? `parse_dal_slot_import_signal` limite implicite vs explicite.
- [ ] Headers HTTP Michelson : `require_str`/`Contract::from_b58check` sur string non bornée (URL du path `call` générique = attaquant EVM).
- [ ] `Deposit::try_parse` : `to_bytes_le` + `U256::from_little_endian` — `amount_bytes` > 32 octets (ticket forgé) → panic/troncature ? `as_u64` « obviously safe as we deposit CTEZ » à vérifier si ticket > u64.
- [ ] CRAC depth cap 128 borne la récursion mais pas la **taille du body propagé** par hop (amplification).
- [ ] Chemin simulation (`SIMULATION_TAG`) plus permissif exploitable ?

## Findings confirmés
**Aucun.** 14 candidats réfutés par Opus : bornes des chunks (MAXIMUM_NUMBER_OF_CHUNKS, MAX_SIZE_PER_CHUNK), `Vec` dimensionné par champ attaquant, `Deposit::try_parse` (`to_bytes_le`/`as_u64`), DAL slot import, amplification cross-hop / chemin simulation — tous écartés.

## Candidats écartés
14 candidats réfutés. Détail : transcript workflow `wm3199xfx`.

## Vecteurs de test
Grep `Vec::with_capacity`/`to_bytes_le`/`as_u64` + allocations dimensionnées par champ décodé ; message inbox avec champ longueur géant ; ticket avec amount > 32 octets ; body amplifié par hop.
