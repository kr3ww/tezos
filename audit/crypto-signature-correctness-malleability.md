# N5 — Correction & malléabilité des signatures (split + steal)

> **Domaine** mir-vs-proto/kernel · **Sévérité max** 🔴 · **Axes** C1+C2+C3 (lentille crypto) · **Statut** ✅ OPUS — high-S = vuln **historique CORRIGÉE** (`3f8dc203bc`, 2026-04-22) ; ed25519/P256/BLS vérifiés sains ; replay seqkey → fiche #25 ; 21 réfutés (workflow `wz61enluu`, 2026-06-18)
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous. Distinct de `gas-crypto-cost-and-key-coverage` (coût) : ici la **correction**.

## Objectif
Vérifier que la vérification de signature (CHECK_SIGNATURE Michelson, précompile `verify_tezos_signature`, BLS) accepte exactement les mêmes triplets (clé, sig, msg) que L1 — sans malléabilité ni divergence.

## Invariant à prouver
`verify_mir(k,s,m) == verify_L1(k,s,m)` pour tout triplet ; forme canonique de signature exigée (low-S) ; pas de double-hash caché ; subgroup checks BLS corrects.

## Modèle de menace
**Split de consensus déterministe** + **malléabilité** : L1 (`src/lib_crypto/secp256k1.ml:330`, C-lib libsecp256k1) **rejette les signatures high-S** ; Tezos X (`tezos-crypto-rs` → `libsecp256k1::Signature::parse_standard_slice` + `verify` Rust) **accepte le high-S**. → une signature `(r, n−s)` est acceptée sur L2, rejetée sur L1, sur tout contrat utilisant CHECK_SIGNATURE (ledger FA1.2/FA2). Aggravant : le commentaire de coût (`constants.rs:186`) revendique un *« low-S malleability check »* **jamais implémenté**.

## Zones de code
- **L1** : `src/lib_crypto/secp256k1.ml:330` (`Sign.verify_exn`, rejette high-S).
- **kernel/mir** : CHECK_SIGNATURE mir + précompile `verify_tezos_signature` (re-`blake2b256` le `hash` en interne → payload vérifié = `blake2b256(hash)`, invisible dans l'ABI ; courbe dictée par la clé seule, sans validation du schéma), `revm/src/precompiles/constants.rs:186/189`, `contrib/mir/src/bls.rs` (subgroup check, DST Aug vs `signature_v1`), `change_sequencer_key.rs:104` (« nom_read_exact isn't compliant with the encoding on OCAML »).

## Checklist d'attaque
- [ ] secp256k1 high-S : mir/précompile accepte `(r, n−s)` que L1 rejette → témoin de split.
- [ ] Précompile `verify_tezos_signature` : double-hash du `hash` (vérifie `blake2b256(hash)` au lieu de `hash`) — intentionnel ? cohérent avec l'appelant Solidity ?
- [ ] Courbe dictée par la clé seule (Unknown 64o coercé) : sans validation du schéma → confusion de schéma ?
- [ ] BLS tz4 : subgroup check, DST (Aug) vs `signature_v1`, sérialisation des points ; chemin atteignable mais non provisionné en gas (`constants.rs:189`).
- [ ] ed25519 : `verify_strict` (cohérent L1) — confirmer pas de malléabilité.
- [ ] Encodage clé/sig `nom_read_exact` non conforme à l'OCaml (`change_sequencer_key.rs:104`).

## Findings confirmés

| Sév | Titre | L1 | mir/kernel | Input témoin | Statut |
|-----|-------|----|-----------|--------------|--------|
| 🔵 | secp256k1 **high-S accepté** (malléabilité / divergence L1) | `secp256k1.ml:330/338` (`Sign.verify_exn`, rejette high-S) | `sdk/rust/crypto/src/hash.rs:727-729` | sig low-S → jumeau `(r, n−s)` | ✅ **RÉSOLU** (commit `3f8dc203bc`, 2026-04-22) |

**F1 (historique, corrigé).** Avant `3f8dc203bc` (2026-04-22), `PublicKeySecp256k1::verify_signature` appelait `libsecp256k1::verify` **sans contrôle de S** → une signature high-S `(r, n−s)` était **acceptée** par Tezos X (CHECK_SIGNATURE mir + précompile `verify_tezos_signature`) alors que L1 (`Sign.verify_exn` via la C-lib Bitcoin Core, low-S enforced) la **rejette** → split de consensus / malléabilité. Le fix `hash.rs:727-729` (`if sig.s.is_high() { return Ok(false); }`) est mergé (ancêtre de HEAD) avec test de régression.
**⚠️ Action RC** : confirmer que le commit `3f8dc203bc` est bien **présent dans la branche de la RC** (sinon régression). → suggestion `S3`.

**Replay de rotation séquenceur** (remonté par la sonde `verify-precompile`) : `change_sequencer_key` lie la signature à la seule clé publique → **rejouable**. Finding consigné dans sa fiche dédiée → [`sequencer-key-rotation-replay`](sequencer-key-rotation-replay.md) (🟡 CONFIRMÉ).

## Vérifiés sains (confirmations négatives Opus)
- **ed25519** : `verify_strict` (ed25519-dalek 2.0.0, `hash.rs:694`) → canonicité stricte, anti-malléabilité ; conforme L1.
- **ed25519/P256** : hachage message blake2b-256 unique (`hash.rs:692/758`), sign/verify symétriques, pas de double-hash.
- **BLS, précompiles crypto EVM** (ecrecover, bn256, modexp, blake2f…) : aucun candidat survivant (21 réfutés).

## Candidats écartés
21 candidats réfutés. Détail : transcript workflow `wz61enluu`.

## Vecteurs de test
CHECK_SIGNATURE avec signature high-S `(r, n−s)` valide → comparer L1 vs L2 ; BLS hors sous-groupe ; vecteurs ed25519/secp/P256 conformes.
