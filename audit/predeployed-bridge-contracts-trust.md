# G3 — Contrats Solidity prédéployés comme base de confiance (bridge XTZ/FA, forwarder)

> **Domaine** boundary · **Sévérité max** 🔴 · **Axes** gap-closing (proposé, hors vote Borda) · **Statut** ✅ OPUS — 0 finding (29 réfutés, `.sol` prédéployés lus) — workflow `wp2utzn2v`, 2026-06-18
> Pipeline : Haiku trouve → Opus 4.8 vérifie → findings ci-dessous.
> ⚠️ Périmètre partiellement hors « diff L1/mir/kernel Rust » : une partie de la logique fund-safety vit dans du **bytecode Solidity** prédéployé. Auditer (a) l'**ancrage de confiance** côté Rust et (b) signaler que la **source Solidity** mérite un audit dédié.

## Objectif
Vérifier que les invariants fund-safety délégués aux contrats Solidity prédéployés (bridge XTZ, bridge FA, internal forwarder) sont (a) correctement épinglés par hash de code et non substituables, et (b) que le couplage `amount ↔ burn` du retrait y est bien réalisé.

## Invariant à prouver
Les adresses bridge/forwarder pointent toujours vers un bytecode connu et épinglé ; le precompile outbox ne fait confiance qu'à ces adresses ; le burn de `msg.value` côté Solidity est exactement le `amount` propagé au message outbox.

## Modèle de menace
Le precompile `send_outbox_message` fait `push_withdrawal` depuis l'`amount` du calldata **sans débiter/brûler lui-même** — le burn vit dans le contrat Solidity appelant, gardé par `guard()`. Si le code-hash n'est pas épinglé / la guard est contournable / le contrat Solidity a un bug → **claim L1 sans burn L2 = vol direct** ; mint si le bridge de deposit est substituable.

## Zones de code
- **kernel** : `revm/src/precompiles/send_outbox_message.rs` (`guard(&[XTZ_BRIDGE_SOL_ADDR, FA_BRIDGE_SOL_ADDR])`, `push_withdrawal`), `check_code_hash_validity` / code-hash pinning, `revm/src/precompiles/constants.rs` (adresses prédéployées), `tezosx-tezos-runtime/src/alias_forwarder.rs`, déploiement initial des contrats (`migration.rs`/bootstrap).
- **Solidity** (à localiser / signaler) : sources des contrats bridge XTZ/FA et internal forwarder.

## Checklist d'attaque
- [ ] `guard()` : la liste d'autorisation (adresses bridge) est-elle exhaustive et non contournable (appelant usurpable, DELEGATECALL, cf. fiche header-trust) ?
- [ ] Code-hash pinning : `check_code_hash_validity` couvre-t-il **toutes** les adresses de confiance ? Un attaquant peut-il déployer/écraser du code à une de ces adresses (cf. fiche aliasing, EIP-7702) ?
- [ ] Couplage `amount↔burn` : le contrat Solidity brûle bien `msg.value == amount` avant que le precompile n'émette le message ? Atomicité (cf. fiche atomicity) ?
- [ ] Bridge de deposit : le contrat qui mint la représentation L2 est-il le seul autorisé, épinglé, et mint-il exactement le montant déposé (cf. fiche bridge-deposit) ?
- [ ] Internal forwarder : peut-il être détourné pour relayer un appel au nom d'un tiers ?
- [ ] **Signaler** : la correction du bytecode Solidity lui-même (reentrancy, access-control) est hors des 35 fiches Rust → audit Solidity dédié recommandé.

## Findings confirmés
**Aucun.** 29 candidats réfutés par Opus, **y compris la lecture des contrats Solidity prédéployés** (`revm/contracts/predeployed/*.sol`) : épinglage code-hash, exhaustivité de l'allow-list `guard()`, reentrancy/access-control des bridges, détournement du forwarder, confiance deposit-mint — tous écartés. Base de confiance jugée saine sur le périmètre auditable.

## Candidats écartés
29 candidats réfutés. Détail : transcript workflow `wp2utzn2v`.

## Vecteurs de test
Tenter d'appeler `send_outbox_message` depuis une adresse hors allow-list ; substituer le code d'une adresse bridge ; émettre un retrait sans burn équivalent.
