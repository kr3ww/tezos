# 12 — Coût crypto (CHECK_SIGNATURE) & couverture des types de clés

> **Domaine** mir-vs-proto · **Sévérité max** 🟡 (🔴 si mldsa44 actif en Michelson sur la cible) · **Axes** B12, B14 · **Statut** ✅ OPUS — 1 🟡 (sous-facturation décodage clé BLS, DoS), **partiellement connu L2-1682** ; 5 réfutés — workflow `wypa9o05n`, 2026-06-19
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Vérifier les coûts de vérification de signature et la couverture des schémas de clés/signatures récents (mldsa44, BLS) entre mir et alpha.

## Invariant à prouver
Tout schéma de clé exposé en Michelson sur la cible est supporté par mir (gas + encodage + UNPACK) avec le même coût qu'alpha.

## Modèle de menace
Coût crypto divergent → split de receipt. Schéma de clé non couvert (mldsa44) → mir rejette/mal-facture une valeur que L1 accepte.

## Zones de code
- **L1** : `michelson_v1_gas_costs_generated.ml` (`cost_N_ICheck_signature_*`, `cost_*_mldsa44`), `michelson_v1_primitives.ml` (key types).
- **mir** : `gas.rs:1142` (`check_signature` : Ed25519=48395, Secp=183265, P256=487855, Bls=1.57M+35*len), `:200-225` (`KEY_*`/`KEY_HASH_*` max-of-4 hardcodés), `:996-1010` (`comparable_size` Key/Signature/KeyHash), TODO L2-1315 (« crypto sous-facturée »).

## Checklist d'attaque
- [ ] mir ne gère que Ed25519/Secp256k1/P256/Bls — alpha a-t-il `mldsa44` exposé en Michelson ? Si oui : tailles gas, PACK (`Key::to_bytes`), UNPACK.
- [ ] Constantes BLS hardcodées max-of-4 : l'ajout de mldsa44 change-t-il le `max` côté L1 (constante mir devient fausse) ?
- [ ] `check_signature` par schéma ⟷ `cost_N_ICheck_signature_{ed25519,secp256k1,p256}` ; BLS « hors re-benchmark ».
- [ ] `pairing_check`, `mul_bls_*`, `BLS_G1/G2/FR` (TODO L2-1315 fits suspects).
- [ ] Tailles fixes leaves comparables : Key Ed25519=33/autres=34/Bls=49, Signature Bls=96/64, KeyHash=21.

## Findings confirmés

| Sév | Titre | L1 (proto_023) | mir | Input témoin | Statut |
|-----|-------|----------------|-----|--------------|--------|
| 🟡 | Désérialisation de clé/signature **BLS** sous-facturée (constantes KEY_HASH appliquées à la clé complète) | `cost_DECODING_PUBLIC_KEY_bls = 74000` (optimized) / `79000` (readable) | `KEY_OPTIMIZED = 60` / `KEY_READABLE = 3600` (`gas.rs:217-225`, `typechecker.rs:4648/4655`) | UNPACK/PUSH/parse d'une `key` BLS encodée en bytes | ⚠️ **PARTIELLEMENT CONNU — L2-1682 (Backlog, P0)** |

**F1 🟡.** Les constantes mir (commentaire « corresponds to KEY_HASH_bls ») sont copiées du coût de décodage d'un **key-hash** (bon marché, ~3300-3600, où les 4 courbes sont quasi égales) mais appliquées à la désérialisation d'une **clé publique complète**. Or une clé BLS fait un point-deserialize G1/G2 + **subgroup check** (vrai travail CPU). → sous-facturation **~1233×** (optimized, 60 vs 74000) / **~22×** (readable, 3600 vs 79000) → **DoS** via UNPACK/PUSH répété d'une clé BLS. Mismatch modèle-vs-travail-réel (pas un re-benchmark de valeur).
**Linear** : L2-1682 (Backlog, P0) couvre la racine (~1000× vs L1) **mais** cadre « gas/consensus parity », pas l'angle DoS-BLS/subgroup ; le cas `signature` (même constante réutilisée) y est seulement un TODO. **Angle DoS + extension signature = non couvert.** Connexes : L2-1647 (In Progress, validation de point BLS), L2-1384 (Done, note que les *instructions* BLS sont feature-OFF dans le kernel — mais le **décodage de littéral key/signature n'est PAS bls-gated**, donc le finding est live).
**Fix** : facturer le coût de décodage de clé complète par courbe (BLS = 74000/79000), comme L1.

> ⚠️ **MAJ (équipe, 2026-06-19) : BLS non supporté actuellement** dans le kernel live (feature OFF). Le finding est donc **inerte en pratique** (sévérité effective → 🔵/N-A) tant que BLS n'est pas réactivé. À ré-évaluer si/quand BLS est activé (et étendre au cas `signature`). Non bloquant RC.

## Candidats écartés
5 candidats réfutés (overflow longueur clamp `len.min(u32::MAX)`, couverture mldsa44 non exposé sur 023, coûts crypto re-benchmarkés intentionnels). Détail : transcript `wypa9o05n`.

## Vecteurs de test
Inventaire diff des variantes de clés/signatures ; CHECK_SIGNATURE par schéma avec mesure de gas.
