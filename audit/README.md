# Audit de sécurité Tezos X — `audit/`

Audit **différentiel** de sécurité du runtime Michelson de Tezos X (L2 multi-runtimes EVM + Michelson).
La **L1 Tezos** (`src/proto_023_PtSeouLo/lib_protocol/`, OCaml) sert de **spécification de référence** ; `mir`
(`etherlink/kernel_latest/mir/`) réimplémente la VM Michelson en Rust ; le **kernel Tezos X**
(`etherlink/kernel_latest/`) orchestre la L2 et les **cross-runtime atomic calls (CRAC)**.

Objectifs par ordre d'impact : **(1)** corruption de contexte, **(2)** mint/burn non autorisé
(natif / FA1.2 / FA2 / tickets / ERC-20), **(3)** liveness, **(4)** freezing, **(5)** stealing.

## Contenu

| Élément | Description |
|---------|-------------|
| **`index.md`** | **Point d'entrée.** Liste maître des 59 fiches triées par **score Borda** (panel d'agents Opus à lentilles distinctes ; `Σ` = somme des rangs, plus bas = plus prioritaire). Contexte RC, paliers P0–P3, pistes chaudes, matrice de couverture par impact. |
| **`findings.md`** | **Registre des findings confirmés** (survivants de la vérif Opus adversariale), croisés avec l'export Linear. Séparés en 🆕 *nouveaux non trackés* vs ✅ *connus/trackés*. |
| **`suggestions.md`** | Recommandations de **durcissement** (defense-in-depth) — *pas* des findings, pas de bug exploitable confirmé. |
| **`<slug>.md`** (60 fiches) | Une fiche par sujet : objectif, invariant, modèle de menace, zones de code L1 + impl, checklist, `## Findings confirmés`, `## Candidats écartés`, vecteurs de test, statut. |
| **`_review/*.json`** (16) | Votes Borda bruts + sorties des passes de découverte. |

## Familles de fiches

`kernel` (12) · `vm` (8) · `crac` (7) · `gas` (5) · `boundary` (5) · `ser` (4) · `evm` (3) ·
`sequencer` (2) · `outbox` (2) · `mir` (2) · `crypto` · `bridge` · `dal` · `block` · `bigmap` ·
`simulation` · `predeployed` · `enshrined` · `error` · `per`(-block-state) (1 chacune).

## Méthodologie

Pipeline **find → verify** : des sondes étroites (**Haiku** puis **Sonnet**) balaient le code →
chaque candidat est **vérifié en adversarial par un Opus** (réfuter par défaut, citer le code réel,
exiger un témoin exploitable) → seuls les survivants entrent dans une fiche. Classement final par
**vote Borda** de 6 lentilles Opus. Orchestration via workflows multi-agents.

**Cadrages clés :** `mir` est un vecteur **direct** de mint/burn/corruption sur tout contrat Michelson
(hors CRAC, déterministe) ; `overflow-checks` est **OFF en release** → les overflows **wrappent**
silencieusement (corruption/mint, pas panic).

## Findings 🔴 confirmés notables (cf. `findings.md`)

- **`optimized_legacy` (mir) vs `Optimized` (L1)** — divergence d'encodage des combs ≥4 sur tous les
  champs sérialisés (storage durable, big_map, params d'op interne, EMIT, capture APPLY). Fiche #13.
- **Code de lambda non normalisé → PACK divergent** (UNPACK→PACK) → blake2b / expr_hash /
  CHECK_SIGNATURE / clés big_map divergents. Fiche #41.
- **APPLY(ticket) → lambda duplicable → `DUP` duplique le ticket = mint** (tracké L2-1634). Fiches #41, #47.

## Historique des campagnes

- **Juin 2026** — audit large initial : 59 fiches, double passe de découverte + revote Borda 6 lentilles.
- **24 juin 2026** — 4 campagnes ciblées « écriture non autorisée → s'attribuer des tokens »
  (surface d'écriture, bisimulation VM mir↔L1, seam `mir_ctx`, conservation valeur CRAC) :
  **0 bug grave nouveau** ; le périmètre Rust/OCaml Michelson + CRAC ressort **sain**.
  Zones non couvertes : runtime EVM/revm, contrats Solidity prédéployés, node OCaml.

## Navigation rapide

1. Démarrer par **`index.md`** (priorités + pistes chaudes).
2. Pour les bugs à remonter : **`findings.md`** (section 🆕).
3. Détail d'un sujet : ouvrir la **fiche** correspondante.
