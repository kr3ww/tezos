# Vérité-terrain : campagne MIR↔L1 de l'équipe vs couverture de cet audit

L'équipe Tezos X mène une **campagne battle-test « équivalence MIR↔L1 »** (projet Linear `Tezos X Any%`, ~50 issues, série L2-16xx + 1354/1357/1375-1378/1384/1400-1402). C'est la cartographie de référence de l'espace « équivalence sémantique de l'interpréteur Michelson ». Cette note situe ce que **cet audit** a (ou n'a pas) retrouvé indépendamment.

## Re-trouvé indépendamment par cet audit (≈ confirme la méthode)
| Notre fiche | Issue équipe | Statut |
|-------------|--------------|--------|
| #3 COMPARE signature | **L2-1640** | In Review |
| #41/#47 APPLY check_packable (dup ticket) | **L2-1634** | In Review |
| #47 EMIT %default | **L2-1664** | Backlog |
| #29 UNPACK nesting >10000 | **L2-1662** | Backlog |
| #26 gas décodage clé (KEY_HASH cost) | **L2-1682** | Backlog |
| #51 littéraux BLS key/sig invalides | **L2-1647 / L2-1648** | In Progress |
| #50 type_size 2001 | (proche L2-1662 depth, distinct) | — |

## Net-nouveau (PAS dans la campagne équipe — vraie valeur ajoutée)
- **#48 famille gas-typecheck** : `UPDATE n` / `DUP n` / `SELF %ep` / `check_printable` (string + view) ne facturent pas leur coût de typecheck. Absente de la campagne (qui couvre le gas *interprétation*, pas *typecheck*).
- **#13 généralisation `optimized_legacy`** : storage de contrat **durable** + valeur big_map + params d'op interne + EMIT + capture APPLY (eux ont le receipt big_map_diff, pas l'extension durable + storage burn).
- #34 fuite chunks blueprint orphelins ; #38/#55 error-scope (helper `IntoWithRemainder`) — hors campagne MIR (côté kernel).

## RATÉ par cet audit alors que l'équipe le track (faiblesse identifiée)
Groupes rentrés « 0 candidat » dans ma bisim mais où la campagne a des bugs :
- **Tickets** : L2-1641 (JOIN_TICKETS égalité structurelle vs comparable, Backlog), L2-1650 (tickets montant zéro, In Review), L2-1638 (tickets imbriqués, Done), L2-1632/1651 (forge/comptabilité tickets).
- **Crypto** : L2-1657 (Ed25519 small-order CHECK_SIGNATURE, Todo), L2-1645 (BLS AUG vs POP, Backlog).
- **Compteurs d'op interne** : L2-1637 (rejeu, In Review), L2-1644 (cap Too_many_internal_operations, Todo), L2-1676 (reset NAC réentrant, Todo).
- **Collections/types** : L2-1661 (GET/UPDATE n indices 1024..2047, In Review), L2-1659 (VIEW type checks, In Review), L2-1635 (CREATE_CONTRACT child views, In Review), L2-1655 (padding adresse, Backlog), L2-1636 (dual big_map dump, In Review).
- **Parsing** : L2-1375 (timestamp, Done), L2-1655.
- **Erreur de jugement notable** : **L2-1642** (KT1 index off-by-one, première origination index 1 vs 0 de L1, *Done*) — **vu dans notre fiche #24 et écarté à tort comme « by-design cohérent »**. Illustre le biais « réfute par défaut » du mandat initial.

## Leçon
La lecture statique par groupe en **une passe** sous-creuse les groupes denses (tickets, crypto, op-counters), et le mandat « réfute par défaut » a fait dismisser en by-design des vrais bugs (L2-1642). Pour cette classe, la campagne `Tezos X Any%` de l'équipe est **plus complète que cet audit**. Valeur ajoutée de cet audit = surtout les axes **hors campagne** (gas-typecheck, optimized_legacy durable, kernel/CRAC, error-scope).

## Pistes si on veut aller plus loin sur l'équivalence MIR↔L1
1. **Cross-check de la campagne** : prendre les ~50 issues L2-16xx, vérifier lesquelles sont fixées dans la branche RC, et ajouter des témoins là où il manque.
2. **Re-creuser les groupes ratés** (tickets / crypto / op-counters) avec plusieurs agents par groupe, calibrés sur les bugs connus (L2-1641/1645/1650/1657/1637…) pour en trouver d'éventuels **au-delà** de la campagne.
