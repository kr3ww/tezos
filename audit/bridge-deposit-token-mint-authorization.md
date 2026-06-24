# 34 — Deposits & mint/burn de tokens (XTZ natif, FA1.2/FA2 tickets, ERC-20)

> **Domaine** boundary · **Sévérité max** 🔴 · **Axes** gap-closing (mint/burn non autorisé) · **Statut** ✅ OPUS — 0 finding confirmé (17 candidats réfutés ; workflow `wz61enluu`, 2026-06-18)
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Garantir que la création (mint) et la destruction (burn) de valeur sur L2 — XTZ natif via deposit L1, tokens FA1.2/FA2 via tickets bridgés, représentations ERC-20 — ne peuvent se produire **que** sur autorisation légitime (deposit inbox réel, message validé), sans duplication, montant infidèle, ou mint depuis une source forgée.

## Invariant à prouver
`tokens_mintés sur L2 == tokens_verrouillés sur L1` (par token/ticketer) ; un deposit ne peut être minté qu'une fois ; aucun chemin ne permet de mint sans deposit correspondant.

## Modèle de menace
**Unauthorized mint** = inflation / vol direct (frappe de tokens non adossés). **Burn non autorisé** = destruction des fonds d'autrui. Montant infidèle (troncature/overflow) = mint/perte silencieuse.

## Zones de code
- **kernel** : `kernel/src/bridge.rs:281` (`Deposit::try_parse`), `:293` (`amount as u64`, « obviously safe as we deposit CTEZ » — à vérifier), `handle_deposit`/`handle_fa_deposit` (`inbox.rs`), `tezos_execution/src/lib.rs:264` (`burn_pass`), `:563` (`burn_tez`), `enshrined_contracts.rs` (chemins ERC-20 `:312/1114`, `abi_encode_address_uint256`, `:1124/1127` rejet négatif/overflow), `mir_ctx.rs` (ticket), `revm/src/database.rs` (représentation token).
- **L1** (référence ticket/FA) : sémantique des tickets `script_typed_ir.ml`, `ticket_*`.

## Checklist d'attaque
- [ ] `Deposit::try_parse` : `amount` ticket (U256/bytes) → `as_u64` — un ticket forgé transportant > u64 mutez panique/tronque ? Borne réelle vérifiée (pas juste « CTEZ ») ?
- [ ] Deposit XTZ : montant crédité sur L2 == montant verrouillé L1 (pas de double arrondi wei↔mutez, cf. fiche 22).
- [ ] FA1.2/FA2 deposit (ticket) : le ticketer/contenu du ticket est-il validé ? Peut-on déposer un ticket auto-émis (mint arbitraire) ? Unicité du ticket (pas de double dépense d'un même ticket inbox) ?
- [ ] ERC-20 représentation : qui peut appeler le mint/transfer du token enshrined ? Le SENDER/SOURCE du CRAC est-il vérifié (lien fiches 29, 30, 33) ? Un contrat peut-il mint vers une adresse arbitraire ?
- [ ] `burn_tez`/`burn_pass` : burn déclenché uniquement sur le solde du payeur légitime ? Un burn peut-il viser le solde d'un tiers ?
- [ ] Montant : conversion decimals token (FA 0/n déc ↔ ERC-20 18 déc ↔ ticket) sans perte/inflation.
- [ ] Idempotence : un deposit inbox rejoué (cf. fiche 31) ne mint pas deux fois.
- [ ] Simulation (`eth_call`) : un chemin de simulation peut-il mint durablement (état écrit) ?

## Findings confirmés
**Aucun.** 17 candidats réfutés par Opus, dont les pistes chaudes : le `as_u64` du deposit (`bridge.rs:293`) n'est pas exploitable dans les conditions réelles, la validation ticketer/contenu tient, l'autorisation de mint ERC-20 et la cible du burn sont correctes, fidélité des décimales OK.

## Candidats écartés
17 candidats réfutés (cast `as u64`, validation ticketer, autz mint ERC-20, cible du burn, décimales). Détail : transcript workflow `wz61enluu`.

## Vecteurs de test
Deposit ticket forgé (ticketer arbitraire, amount > u64) ; deposit rejoué ; mint ERC-20 depuis source non autorisée ; FA2 multi-token decimals.
