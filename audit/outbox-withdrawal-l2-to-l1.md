# 35 — Withdrawals / outbox L2→L1 (freeze & vol)

> **Domaine** boundary · **Sévérité max** 🔴 · **Axes** gap-closing (freeze/steal funds) · **Statut** ✅ OPUS — 0 finding exploitable (burn↔message couplés atomiquement, guard OK, bijection wei/mutez OK) ; dépendance résiduelle = bytecode Solidity prédéployé (workflow `wz61enluu`, 2026-06-18 ; 16 réfutés)
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.

## Objectif
Garantir que le retrait de fonds de L2 vers L1 (precompile outbox / message de retrait) brûle exactement sur L2 ce qui sera réclamable sur L1, ne peut être ni forgé/rejoué (vol), ni perdu/bloqué (freeze).

## Invariant à prouver
`burn_L2(montant) ⟺ outbox_message(montant, destinataire)` exactement une fois ; tout retrait initié aboutit (pas de fonds brûlés sans message émis) ; aucun message d'outbox non adossé à un burn.

## Modèle de menace
**Freeze** : fonds brûlés sur L2 mais message outbox non émis / non réclamable → fonds perdus à jamais. **Steal** : message outbox forgé/rejoué/dupliqué → réclamer sur L1 sans burn équivalent sur L2 (double-claim).

## Zones de code
- **kernel** : `revm/src/precompiles/send_outbox_message.rs` (precompile de retrait), `revm/src/precompiles/constants.rs`, `revm/src/precompiles/provider.rs`/`mod.rs`, `kernel/src/bridge.rs`, `kernel/src/block.rs`/`sub_block.rs` (émission outbox), `tezos_execution/src/lib.rs` (`burn_tez`/`burn_pass`).
- **référence** : sémantique outbox des smart rollups (`src/proto_alpha/lib_protocol/sc_rollup_*`), commitment/exécution d'outbox.

## Checklist d'attaque
- [ ] Atomicité burn↔message : le burn L2 et l'émission du message outbox sont-ils dans la même transaction atomique (cf. fiche 21) ? Un revert après burn mais avant message → fonds gelés ?
- [ ] Montant : montant brûlé == montant dans le message outbox (conversion wei↔mutez fidèle, cf. fiche 22).
- [ ] Destinataire L1 : adresse de retrait validée (pas de message vers une destination contrôlée par un tiers) ?
- [ ] Unicité / anti-rejeu : un message outbox ne peut être exécuté qu'une fois sur L1 (index/commitment) ; un retrait ne peut être dupliqué dans le kernel.
- [ ] Autorisation : seul le détenteur des fonds peut initier le retrait (SENDER/SOURCE vérifié, lien fiches 29/30/33) ; pas de retrait du solde d'un tiers.
- [ ] Withdrawals de tokens (FA/ERC-20) : burn de la représentation L2 ⟺ libération du ticket/token sur L1 (lien fiche 34).
- [ ] Bornes/panic : montant/payload du message outbox borné (pas de panic, pas d'overflow — lien fiche 17), gas facturé.
- [ ] Simulation : `eth_call` d'un retrait n'émet pas de message durable ni ne brûle.

## Findings confirmés
**Aucun exploitable.** Le chemin de retrait est vérifié sain par Opus :
- **Couplage burn↔message atomique** : burn (XTZ → `burnAddress`) et `push_withdrawal` sont dans la même tx EVM ; le journal `LayeredState` revert (pop du `PushWithdrawal`) si la tx échoue (`xtz_bridge.sol:97-104`, `layered_state.rs:142-145/168-179/218-220`, `lib.rs:679-684/741-742`) → ni double-claim ni burn-sans-message.
- **Bijection montant** : `mutez_from_wei` exige `remainder == 0` (`xtz_bridge.sol:68-78`) → `weiAmount = mutezAmount × 10¹²` exact ; même montant brûlé et envoyé en outbox.
- **Autorisation** : `guard()` restreint l'appel du précompile aux seuls `XTZ_BRIDGE_SOL_ADDR`/`FA_BRIDGE_SOL_ADDR` (`send_outbox_message.rs:475-480`), rejette delegatecall/callcode/staticcall (`guard.rs:18-41`).

## ⚠️ Dépendance résiduelle
La sûreté du burn repose sur la **correction du bytecode Solidity prédéployé** (bridges XTZ/FA). Hors périmètre des fiches Rust → couvert par [`predeployed-bridge-contracts-trust`](predeployed-bridge-contracts-trust.md) + audit Solidity dédié.

## Candidats écartés
16 candidats réfutés (atomicité, anti-rejeu, autorisation, fidélité, tokens FA/ERC-20). Détail : transcript workflow `wz61enluu`.

## Vecteurs de test
Retrait avec revert après burn ; message outbox rejoué/dupliqué ; retrait du solde d'un tiers ; montant à décimales fines ; withdrawal token FA/ERC-20.
