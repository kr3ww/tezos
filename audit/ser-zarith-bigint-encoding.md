# 13 — Encodage Zarith / BigInt (réimplémentation Rust)

> **Domaine** mir-vs-proto · **Sévérité max** 🔴 · **Axes** B8 · **Statut** ✅ OPUS — 0 finding (12 réfutés ; réf L1 proto_023) — workflows `wmqmyak3c`/`wolmwujcf`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.
> **Brique partagée** : dépendance de la fiche 14 (PACK) et de la fiche 20 (state root storage).

## Objectif
Auditer la réimplémentation Rust du Zarith (encode + decode) : minimalité, signe, negative-zero, round-trip.

## Invariant à prouver
encode/decode mir = inverse exact l'un de l'autre ET = encodage L1 (forme minimale unique), pour tout entier (y compris signés, zéro, négatif).

## Modèle de menace
Zarith réécrit à la main = source classique de divergence → soit **hash ≠** (PACK, fiche 16), soit **UNPACK accepte ce que L1 rejette** (soundness, fiche 15).

## Zones de code
- **L1** : `data-encoding` (`Z`), `script_repr` zarith reader (erreur `Trailing_zero`).
- **mir** : `serializer/decode.rs:392` (`decode_int` : bit signe en bit 6, 7 bits/octet, continuation bit 7, `from_bytes_le`), `:412` (`ZarithTrailingZero`), `serializer/encode.rs:160` (`NUMBER_TAG` + `Zarith.bin_write`).

## Checklist d'attaque
- [ ] Decode : assemblage LSB-first, bit de signe, continuation — ⟷ L1.
- [ ] Rejet non-canonique : octet de continuation final `0x00` → `ZarithTrailingZero` ⟷ L1 `Trailing_zero`.
- [ ] Cas spéciaux : `0x00` (zéro canonique), `0x40` (negative-zero) — L1 traite negative-zero comment (zéro vs erreur) ? `BigInt::from_bytes_le(Minus, [0])` normalise-t-il en 0 (divergence) ?
- [ ] Encode : `Zarith.bin_write` (`tezos_data_encoding`) = inverse exact du decode mir ET de L1 (round-trip + minimalité).
- [ ] `byte_size`/`MichelineSize.zariths` (`BigInt::bits`) cohérents avec le nombre d'octets émis.
- [ ] Timestamp = Int : epoch (possiblement négatif) round-trippe.

## Findings confirmés
| Sév | Titre | L1 | mir | Input témoin | Statut |
|-----|-------|----|-----|--------------|--------|
**Aucun.** 12 candidats réfutés par Opus (réf L1 = `proto_023_PtSeouLo`) : negative-zero `0x40`, trailing-zero / octets sur-longs, round-trip & minimalité encode/decode, `byte_size` + timestamp négatif — tous écartés. Réimplémentation zarith jugée conforme.

## Candidats écartés
12 candidats réfutés. Détail : transcripts `wmqmyak3c`/`wolmwujcf`.

## Vecteurs de test
Corpus d'octets non-canoniques (trailing-zero, sur-longs, negative-zero) ; round-trip d'entiers aux frontières de 7 bits ; timestamp négatif.
