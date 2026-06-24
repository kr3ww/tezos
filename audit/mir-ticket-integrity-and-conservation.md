# G6 — Intégrité & conservation des tickets dans mir (mint non autorisé)

> **Domaine** mir-vs-proto · **Sévérité max** 🔴 · **Axes** gap-closing (proposé, hors vote Borda) · **Statut** ✅ OPUS — 0 finding (intégrité tickets vérifiée saine) ; 1 lacune de test → `suggestions.md` S2 (workflow `wz61enluu`, 2026-06-18 ; 9 réfutés)
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.
> ⚠️ **Vecteur de mint direct** : les tickets sont la primitive Michelson porteuse de valeur. Sur Tezos X, les deposits bridgés et les assets FA2 sont des tickets. Un bug mir ici = **création/destruction de valeur déterministe**, sans passer par CRAC/bridge, et **non corrigée par l'accord réseau** (tous les nœuds minten le même montant non adossé).

## Objectif
Vérifier que les opérations runtime sur les tickets dans mir (`TICKET`, `READ_TICKET`, `SPLIT_TICKET`, `JOIN_TICKETS`) conservent exactement la valeur, ne dupliquent jamais un ticket, et calculent les amounts identiquement à L1.

## Invariant à prouver
La somme des amounts de tickets est conservée : `SPLIT` puis `JOIN` = identité ; `JOIN(a,b).amount = a.amount + b.amount` ; aucun chemin (DUP, DUP n, PAIR/UNPAIR, DIP, big_map) ne duplique un ticket ; `READ_TICKET` est non destructif et rend le bon amount.

## Modèle de menace
**Mint non autorisé** : duplication de ticket (→ doubler un asset FA2/natif), `JOIN` qui sur-additionne (overflow nat mal géré), `SPLIT` qui ne décrémente pas correctement, `TICKET` qui crée un amount ≠ demandé. **Burn/perte** : `SPLIT`/`JOIN` qui perd de l'amount. Tous **déterministes, hors CRAC/bridge**.

## Zones de code
- **L1** : `script_interpreter.ml` (`ITicket`/`IRead_ticket`/`ISplit_ticket`/`IJoin_tickets`), `script_typed_ir.ml` (type ticket, `ticket_amount` en nat positif), `ticket_scanner.ml`/`ticket_amount.ml`, règle non-duplicable au typecheck (`script_ir_translator.ml`).
- **mir** : `contrib/mir/src/interpreter.rs` (overloads Ticket/ReadTicket/SplitTicket/JoinTickets), `ast.rs` (représentation ticket, partage `Rc` — risque de duplication via partage ?), `typechecker.rs` (non-dupable).

## Checklist d'attaque
- [ ] `TICKET` : amount = nat ; sur alpha `TICKET` rend `option` et **échoue sur amount 0** → mir rend-il `None` sur 0 ? amount créé == amount demandé ?
- [ ] `SPLIT_TICKET` : `(a,b)` avec `a+b == amount_original`, **les deux non nuls** sinon `None`. Vérifier qu'aucun amount n'est créé/perdu ; `a`, `b` recalculés en nat.
- [ ] `JOIN_TICKETS` : même ticketer + même content requis ; `amount = a+b` (overflow nat ? L1 = Z arbitraire, mir = ?) ; `None` si ticketer/content diffèrent.
- [ ] `READ_TICKET` : rend `(ticketer, content, amount)` **et** le ticket lui-même intact (non destructif) ; amount exact.
- [ ] **Non-duplication** : DUP interdit au typecheck — vérifier qu'aucun chemin runtime (DUP n, partage `Rc` dans `ast.rs`, PAIR puis CAR/CDR, big_map GET/UPDATE, ITER) ne produit deux tickets partageant/clonant l'amount.
- [ ] Ticket en storage/big_map : amount préservé sur round-trip store/load (lien fiches encodage).
- [ ] Identité du ticketer (address) comparée correctement (lien fiche total-order) — un mauvais compare permet `JOIN` de tickets de ticketers différents = mint.
- [ ] Cohérence avec la table de tickets du kernel (si conservation Michelson-tickets ↔ ledger kernel) — lien fiches bridge/value-conservation.

## Findings confirmés
**Aucun.** Intégrité des tickets vérifiée saine par Opus :
- `TICKET` : amount nat, **échoue (None) sur 0** (`interpreter.rs:2906-2922`) ; `JOIN_TICKETS` somme en `BigUint` (pas d'overflow) avec contrôle ticketer+content (`:3003-3006`) ; `SPLIT_TICKET` conserve l'amount.
- `READ_TICKET` **non destructif** (`interpreter.rs:2926` `stack.get(0)`, pas `pop`) ; résultat = `pair(address,(content,nat))` **inerte** (pas un Ticket re-dépensable) → pas de duplication (`ast.rs:1415-1424`, `typechecker.rs:3464-3469`).

## Suggestions (hardening)
- **S2** : pas de test couvrant `TICKET` avec amount=0 (branche `None` correcte mais non testée, `interpreter.rs:2906-2923` vs test `:6814-6834`). → `suggestions.md` S2.

## Candidats écartés
9 candidats réfutés (duplication via `Rc`/DUP n/big_map, overflow JOIN, round-trip storage). Détail : transcript workflow `wz61enluu`.

## Vecteurs de test
`SPLIT` puis `JOIN` round-trip ; `JOIN` de gros amounts (overflow) ; `TICKET 0` ; tentative de duplication via DUP n / big_map / PAIR-CAR ; `JOIN` de ticketers distincts.
